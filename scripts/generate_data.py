"""
Generate realistic, messy raw data for Kestrel Cloud, a fictional GPU inference platform.

Kestrel sells two things:
  * serverless inference, billed per million input / output tokens
  * dedicated GPU deployments, billed per GPU-hour

Customers either pay as they go (PAYG) or sign a monthly committed-spend contract
(a discount in exchange for a monthly minimum). Usage arrives as metering events.

The script writes four "raw" extracts to data/raw/, the way they would land from
upstream systems, including the problems real pipelines have to deal with:

  crm_accounts.csv          messy names, segments, dates, test accounts, merged duplicates
  contract_changes.csv      append-only contract changelog (new, amendment, renewal, cancellation)
  usage_events.csv          duplicates, late arrivals, mixed timestamp formats, model aliases,
                            null accounts, negative meter readings, unknown models
  invoices.csv              what the billing system actually invoiced, with real-world errors
                            (a price change applied late, unbilled overage, a double invoice,
                            missing invoices, and usage that arrived after the invoice run)

Only the Python standard library is used. The output is deterministic (fixed seed).

Usage:  python scripts/generate_data.py [--out data/raw] [--seed 42]
"""
from __future__ import annotations

import argparse
import csv
import math
import os
import random
from collections import defaultdict
from datetime import date, datetime, timedelta, timezone

USAGE_START = date(2025, 1, 1)
USAGE_END = date(2026, 11, 30)  # last day of usage in the extract
EXTRACT_AT = datetime(2026, 12, 8, 0, 0, tzinfo=timezone.utc)  # when the raw files were pulled

# ---------------------------------------------------------------------------
# Reference data (kept in sync with seeds/price_book.csv)
# ---------------------------------------------------------------------------
SERVERLESS_MODELS = {
    # model_id: (launch_date, [(effective_from, input_price_per_1m, output_price_per_1m), ...])
    "llama-3.1-8b-instruct": (date(2025, 1, 1), [(date(2025, 1, 1), 0.10, 0.10)]),
    "llama-3.1-70b-instruct": (
        date(2025, 1, 1),
        [(date(2025, 1, 1), 0.88, 0.88), (date(2026, 6, 1), 0.60, 0.60)],
    ),
    "qwen-2.5-72b-instruct": (date(2025, 1, 1), [(date(2025, 1, 1), 0.90, 0.90)]),
    "deepseek-v3": (date(2025, 7, 1), [(date(2025, 7, 1), 0.50, 1.50)]),
    "gpt-oss-120b": (date(2025, 10, 1), [(date(2025, 10, 1), 0.15, 0.60)]),
}
GPU_TYPES = {
    # gpu: [(effective_from, price_per_gpu_hour)]
    "h100-80gb": [(date(2025, 1, 1), 3.95), (date(2026, 4, 1), 3.25)],
    "a100-80gb": [(date(2025, 1, 1), 2.40)],
    "l4": [(date(2025, 1, 1), 0.80)],
}
# The raw names upstream services actually send (see seeds/sku_aliases.csv)
MODEL_RAW_NAMES = {
    "llama-3.1-8b-instruct": ["llama-3.1-8b-instruct", "meta-llama/Llama-3.1-8B-Instruct", "Llama-3.1-8B"],
    "llama-3.1-70b-instruct": ["llama-3.1-70b-instruct", "meta-llama/Llama-3.1-70B-Instruct", "LLAMA-3.1-70B-INSTRUCT "],
    "qwen-2.5-72b-instruct": ["qwen-2.5-72b-instruct", "Qwen/Qwen2.5-72B-Instruct"],
    "deepseek-v3": ["deepseek-v3", "deepseek-ai/DeepSeek-V3"],
    "gpt-oss-120b": ["gpt-oss-120b", "openai/gpt-oss-120b"],
}
GPU_RAW_NAMES = {
    "h100-80gb": ["h100-80gb", "H100", "nvidia-h100-80gb-hbm3"],
    "a100-80gb": ["a100-80gb", "A100 80GB", "nvidia-a100-sxm4-80gb"],
    "l4": ["l4", "NVIDIA-L4"],
}

SEGMENTS = {
    # segment: (share, base daily list spend usd, growth mean, growth sd, churn prob, commit prob, discount)
    "startup": (0.52, 45.0, 0.035, 0.07, 0.45, 0.06, 0.08),
    "mid_market": (0.31, 260.0, 0.025, 0.045, 0.18, 0.40, 0.12),
    "enterprise": (0.17, 1150.0, 0.02, 0.035, 0.06, 0.85, 0.20),
}
SEGMENT_RAW = {
    "startup": ["Startup", "startup", "STARTUP", "start-up"],
    "mid_market": ["Mid-Market", "mid market", "MM", "Mid Market"],
    "enterprise": ["Enterprise", "ENT", "enterprise", "Ent."],
}
REGIONS = ["NA", "EMEA", "APAC"]
OWNERS = ["Avery Chen", "Jordan Patel", "Sam Okafor", "Riley Novak", "Casey Lindqvist", "Morgan Silva"]
NAME_A = ["Bluefin", "Copperleaf", "Northwind", "Quillstack", "Lumen", "Harbor", "Juniper", "Vantage",
          "Basalt", "Ember", "Saffron", "Tidal", "Orchard", "Granite", "Halcyon", "Mosaic", "Parallax",
          "Redwood", "Sparrow", "Cobalt", "Willow", "Atlas", "Nimbus", "Polaris", "Kindling", "Meridian"]
NAME_B = ["Labs", "AI", "Health", "Robotics", "Analytics", "Systems", "Media", "Bio", "Logistics",
          "Learning", "Security", "Finance", "Studio", "Search", "Voice"]
NAME_SUFFIX = ["", "", "", " Inc.", " Inc", ", Inc.", " LLC", " Ltd"]

N_ACCOUNTS = 110


def month_start(d: date) -> date:
    return d.replace(day=1)


def add_months(d: date, n: int) -> date:
    y, m = divmod(d.month - 1 + n, 12)
    return date(d.year + y, m + 1, 1)


def months_between(a: date, b: date) -> int:
    return (b.year - a.year) * 12 + (b.month - a.month)


def price_on(prices, d: date):
    """prices: list of (effective_from, *values) sorted asc. Return values effective on d."""
    current = None
    for row in prices:
        if row[0] <= d:
            current = row[1:]
    return current


def daterange(a: date, b: date):
    d = a
    while d <= b:
        yield d
        d += timedelta(days=1)


class Gen:
    def __init__(self, seed: int):
        self.r = random.Random(seed)
        self._hex_counter = 0

    def hex_id(self, prefix: str, n: int = 16) -> str:
        return prefix + "".join(self.r.choice("0123456789abcdef") for _ in range(n))

    # ------------------------------------------------------------------ accounts
    def build_accounts(self):
        r = self.r
        used_names = set()
        accounts = []
        for i in range(N_ACCOUNTS):
            seg = r.choices(list(SEGMENTS), weights=[v[0] for v in SEGMENTS.values()])[0]
            share, base, gmean, gsd, churn_p, commit_p, disc = SEGMENTS[seg]
            while True:
                name = f"{r.choice(NAME_A)} {r.choice(NAME_B)}"
                if name not in used_names:
                    used_names.add(name)
                    break
            # more customers sign up later (a growing business)
            k = int((r.random() ** 0.7) * 21)  # months after Jan 2025, 0..20
            created = add_months(USAGE_START, k) + timedelta(days=r.randint(0, 27))
            first_usage = created + timedelta(days=r.randint(0, 20))
            if first_usage > USAGE_END - timedelta(days=20):
                first_usage = USAGE_END - timedelta(days=20)
            acct = {
                "account_id": f"ACC-{1001 + i}",
                "name": name,
                "segment": seg,
                "region": r.choices(REGIONS, weights=[0.6, 0.25, 0.15])[0],
                "owner": r.choice(OWNERS),
                "created": created,
                "first_usage": first_usage,
                "base": base * math.exp(r.gauss(0, 0.45)),
                "growth": r.gauss(gmean, gsd),
                "commit_p": commit_p,
                "discount": disc,
                "gpu_share": 0.0,
                "gpu_type": None,
                "is_test": False,
            }
            # product mix
            gpu_p = {"startup": 0.15, "mid_market": 0.40, "enterprise": 0.70}[seg]
            if r.random() < gpu_p:
                acct["gpu_share"] = r.uniform(0.3, 0.7)
                acct["gpu_type"] = r.choices(list(GPU_TYPES), weights=[0.55 if seg == "enterprise" else 0.3, 0.35, 0.3])[0]
            launched = [m for m, (ld, _) in SERVERLESS_MODELS.items() if ld <= first_usage]
            acct["models"] = r.sample(launched, k=min(len(launched), r.randint(1, 3)))
            acct["adopts_new_models"] = r.random() < 0.35
            # churn
            acct["churn_date"] = None
            acct["reactivate_date"] = None
            if r.random() < churn_p:
                life_days = r.randint(45, 360)
                cd = first_usage + timedelta(days=life_days)
                if cd < USAGE_END - timedelta(days=30):
                    acct["churn_date"] = cd
                    if r.random() < 0.25:
                        rd = cd + timedelta(days=r.randint(60, 130))
                        if rd < USAGE_END - timedelta(days=10):
                            acct["reactivate_date"] = rd
            accounts.append(acct)

        # internal / test accounts (must be excluded from revenue)
        for j, name in enumerate(["Kestrel Internal QA", "test account - do not bill", "Kestrel Load Testing"]):
            accounts.append({
                "account_id": f"ACC-{9001 + j}", "name": name, "segment": "startup", "region": "NA",
                "owner": "", "created": date(2025, 1, 2), "first_usage": date(2025, 1, 5),
                "base": 30.0, "growth": 0.0, "commit_p": 0, "discount": 0, "gpu_share": 0.3,
                "gpu_type": "l4", "models": ["llama-3.1-8b-instruct"], "adopts_new_models": True,
                "churn_date": None, "reactivate_date": None, "is_test": True,
            })
        self.accounts = accounts

        # duplicate CRM records later merged into a surviving account
        candidates = [a for a in accounts if not a["is_test"] and a["first_usage"] < date(2026, 1, 1)]
        self.merges = {}
        for k, survivor in enumerate(self.r.sample(candidates, 2)):
            dup_id = f"ACC-{1901 + k}"
            self.merges[dup_id] = survivor["account_id"]
            survivor["dup_id"] = dup_id

    def daily_list_spend(self, a, d: date) -> float:
        if d < a["first_usage"]:
            return 0.0
        if a["churn_date"] and d >= a["churn_date"]:
            if not a["reactivate_date"] or d < a["reactivate_date"]:
                return 0.0
        months = (d - a["first_usage"]).days / 30.4
        level = a["base"] * ((1 + a["growth"]) ** months)
        if a["reactivate_date"] and d >= a["reactivate_date"]:
            level *= 0.5
        level = max(level, 2.0)
        return level

    def expected_monthly_spend(self, a, m: date) -> float:
        return self.daily_list_spend(a, m) * 30 * 0.886

    # ------------------------------------------------------------------ contracts
    def build_contracts(self):
        r = self.r
        self.contract_rows = []
        self.terms = defaultdict(dict)  # account_id -> {month_start: (commit, discount)}
        n = 0
        for a in self.accounts:
            if a["is_test"] or r.random() >= a["commit_p"]:
                continue
            start = add_months(month_start(a["first_usage"]), r.randint(1, 4))
            if start > date(2026, 10, 1):
                continue
            n += 1
            contract_id = f"CTR-{5000 + n}"
            discount = round(max(0.03, a["discount"] + r.uniform(-0.04, 0.04)), 2)
            seq = 0

            def emit(change_type, eff: date, commit: float, disc: float):
                nonlocal seq
                seq += 1
                recorded = datetime.combine(eff, datetime.min.time(), tzinfo=timezone.utc) + timedelta(
                    days=r.randint(-20, 12), hours=r.randint(8, 18))
                disc_raw = f"{int(round(disc * 100))}%" if r.random() < 0.4 else f"{disc:.2f}"
                self.contract_rows.append({
                    "change_id": f"{contract_id}-{seq:02d}",
                    "contract_id": contract_id,
                    "account_id": a["account_id"],
                    "change_type": change_type,
                    "plan_type": "committed_spend" if change_type != "cancellation" else "",
                    "monthly_commit_usd": f"{commit:.2f}" if change_type != "cancellation" else "",
                    "discount_pct": disc_raw if change_type != "cancellation" else "",
                    "term_months": "12" if change_type in ("new", "renewal") else "",
                    "effective_date": eff.isoformat(),
                    "recorded_at": recorded.strftime("%Y-%m-%d %H:%M:%S"),
                })

            def commit_for(m: date) -> float:
                spend = self.expected_monthly_spend(a, m) * (1 - discount)
                return max(500.0, round(spend * r.uniform(0.7, 0.9) / 500) * 500)

            commit = commit_for(start)
            emit("new", start, commit, discount)
            term_start = start
            m = start
            amended = False
            while m <= month_start(USAGE_END):
                # mid-term upsell amendment
                if not amended and months_between(term_start, m) == 6 and r.random() < 0.35 and \
                        self.expected_monthly_spend(a, m) * (1 - discount) > commit * 1.2:
                    commit = round(commit * r.uniform(1.3, 1.6) / 500) * 500
                    emit("amendment", m, commit, discount)
                    amended = True
                if months_between(term_start, m) == 12:
                    # term ended: renew if the customer is still active, otherwise cancel
                    if self.daily_list_spend(a, m) > 0 and self.daily_list_spend(a, add_months(m, -1) + timedelta(days=14)) > 0:
                        commit = commit_for(m)
                        emit("renewal", m, commit, discount)
                        term_start = m
                        amended = False
                    else:
                        emit("cancellation", m, 0, 0)
                        break
                self.terms[a["account_id"]][m] = (commit, discount)
                m = add_months(m, 1)
        # the CRM-to-billing sync occasionally sends the same change twice
        dup = self.r.choice(self.contract_rows)
        self.contract_rows.append(dict(dup))

    # ------------------------------------------------------------------ usage
    def build_usage(self):
        r = self.r
        self.events = []  # list of dicts (raw rows)
        # clean truth used for invoicing: (account, month) -> list of (list_amount_correct, list_amount_billing, ingested_at)
        self.truth = defaultdict(list)
        for a in self.accounts:
            models = list(a["models"])
            for d in daterange(max(a["first_usage"], USAGE_START), USAGE_END):
                # new model adoption
                if a["adopts_new_models"]:
                    for mid, (ld, _) in SERVERLESS_MODELS.items():
                        if ld == d and mid not in models:
                            models.append(mid)
                spend = self.daily_list_spend(a, d)
                if spend <= 0:
                    continue
                spend *= (1.0 if d.weekday() < 5 else 0.6) * math.exp(r.gauss(0, 0.25))
                lines = []
                if a["gpu_type"]:
                    lines.append(("dedicated", a["gpu_type"], spend * a["gpu_share"]))
                    rest = spend * (1 - a["gpu_share"])
                else:
                    rest = spend
                weights = [1.0 / (k + 1) for k in range(len(models))]
                tw = sum(weights)
                for mid, w in zip(models, weights):
                    lines.append(("serverless", mid, rest * w / tw))
                for product_line, sku, amount in lines:
                    for part in self._split(amount):
                        self._emit_event(a, d, product_line, sku, part)

    def _split(self, amount):
        k = self.r.choice([1, 1, 2, 2, 3])
        cuts = sorted(self.r.random() for _ in range(k - 1))
        bounds = [0.0] + cuts + [1.0]
        return [amount * (bounds[i + 1] - bounds[i]) for i in range(k)]

    def _emit_event(self, a, d: date, product_line: str, sku: str, amount: float):
        r = self.r
        ts = datetime.combine(d, datetime.min.time(), tzinfo=timezone.utc) + timedelta(seconds=r.randint(0, 86399))
        row = {
            "event_id": self.hex_id("evt_"),
            "account_id": a["account_id"],
            "product_line": product_line,
            "model_name": "",
            "gpu_type": "",
            "input_tokens": "",
            "output_tokens": "",
            "gpu_seconds": "",
            "region": a["region"].lower() if r.random() < 0.5 else {"NA": "us-west-2", "EMEA": "eu-central-1", "APAC": "ap-south-1"}[a["region"]],
        }
        if product_line == "serverless":
            p_in, p_out = price_on([(p[0], p[1], p[2]) for p in SERVERLESS_MODELS[sku][1]], d)
            ratio = r.uniform(2.0, 5.0)  # input:output tokens
            out_tok = int(amount * 1e6 / (ratio * p_in + p_out))
            in_tok = int(out_tok * ratio)
            if out_tok <= 0:
                return
            row.update(model_name=r.choice(MODEL_RAW_NAMES[sku]), input_tokens=str(in_tok), output_tokens=str(out_tok))
            list_amount = in_tok / 1e6 * p_in + out_tok / 1e6 * p_out
            billing_amount = list_amount
        else:
            (p,) = price_on(GPU_TYPES[sku], d)
            gpu_seconds = int(amount / p * 3600)
            if gpu_seconds <= 0:
                return
            row.update(gpu_type=r.choice(GPU_RAW_NAMES[sku]), gpu_seconds=str(gpu_seconds),
                       model_name=r.choice(["", "", "custom-finetune", "llama-3.1-70b-instruct"]))
            list_amount = gpu_seconds / 3600 * p
            # BILLING ERROR 1: the billing system kept charging the old H100 price for two months
            if sku == "h100-80gb" and date(2026, 4, 1) <= d < date(2026, 6, 1):
                billing_amount = gpu_seconds / 3600 * 3.95
            else:
                billing_amount = list_amount

        # ingestion latency: usually minutes, sometimes days (late-arriving data)
        if r.random() < 0.03:
            ingested = ts + timedelta(days=r.randint(2, 12), minutes=r.randint(0, 600))
        else:
            ingested = ts + timedelta(minutes=r.randint(2, 95))
        if ingested > EXTRACT_AT:
            return  # not arrived yet when the extract was taken
        row["ingested_at"] = ingested.strftime("%Y-%m-%dT%H:%M:%S.%fZ")[:-4] + "Z"

        # account id used by the event (merged duplicate account keeps sending some events)
        acct_id = a["account_id"]
        if a.get("dup_id") and r.random() < 0.25:
            acct_id = a["dup_id"]
        row["account_id"] = acct_id

        # data quality problems a real pipeline sees
        roll = r.random()
        clean = True
        if roll < 0.003:
            row["account_id"] = ""  # unattributable
            clean = False
        elif roll < 0.0045 and product_line == "serverless":
            row["output_tokens"] = str(-int(row["output_tokens"]))  # meter bug
            clean = False
        elif roll < 0.0055 and product_line == "serverless":
            row["model_name"] = "internal-eval-model"  # unknown sku
            clean = False

        row["event_ts"] = self._format_ts(ts)
        self.events.append(row)
        if r.random() < 0.015:  # client retry -> duplicate delivery with the same event_id
            dup = dict(row)
            dup["ingested_at"] = (ingested + timedelta(minutes=r.randint(1, 30))).strftime("%Y-%m-%dT%H:%M:%S.%fZ")[:-4] + "Z"
            if datetime.strptime(dup["ingested_at"], "%Y-%m-%dT%H:%M:%S.%fZ").replace(tzinfo=timezone.utc) <= EXTRACT_AT:
                self.events.append(dup)

        if clean and not a["is_test"]:
            self.truth[(a["account_id"], month_start(d))].append((list_amount, billing_amount, ingested))

    def _format_ts(self, ts: datetime) -> str:
        roll = self.r.random()
        if roll < 0.70:
            return ts.strftime("%Y-%m-%dT%H:%M:%SZ")
        if roll < 0.90:
            off = self.r.choice([-8, -5, 1, 5.5])
            local = ts + timedelta(hours=off)
            sign = "-" if off < 0 else "+"
            hh = int(abs(off))
            mm = int(round((abs(off) - hh) * 60))
            return local.strftime("%Y-%m-%d %H:%M:%S") + f"{sign}{hh:02d}:{mm:02d}"
        return str(int(ts.timestamp() * 1000))

    # ------------------------------------------------------------------ invoices
    def build_invoices(self):
        r = self.r
        self.invoice_rows = []
        months = defaultdict(set)
        for (acct, m) in self.truth:
            months[acct].add(m)
        # BILLING ERROR 2 target: the committed customer with the most overage in Q3 2026
        def q3_overage(acct):
            total = 0.0
            for m in (date(2026, 7, 1), date(2026, 8, 1), date(2026, 9, 1)):
                commit, disc = self.terms.get(acct, {}).get(m, (0.0, 0.0))
                if commit > 0:
                    usage = sum(b for _, b, _ in self.truth.get((acct, m), []))
                    total += max(usage * (1 - disc) - commit, 0)
            return total
        unbilled_overage_acct = max(self.terms, key=q3_overage) if self.terms else None
        missing = set()
        all_keys = sorted(k for k in self.truth if date(2026, 1, 1) <= k[1] <= date(2026, 10, 1))
        while len(missing) < 2:
            missing.add(r.choice(all_keys))
        n = 0
        for acct in sorted(set(list(months) + list(self.terms))):
            acct_months = set(months.get(acct, set())) | set(self.terms.get(acct, {}))
            for m in sorted(acct_months):
                if m > month_start(USAGE_END):
                    continue
                cutoff = datetime.combine(add_months(m, 1) + timedelta(days=2), datetime.min.time(), tzinfo=timezone.utc) + timedelta(hours=6)
                usage = sum(b for _, b, ing in self.truth.get((acct, m), []) if ing <= cutoff)
                commit, disc = self.terms.get(acct, {}).get(m, (0.0, 0.0))
                discounted = usage * (1 - disc)
                if commit > 0:
                    amount = max(commit, discounted)
                    # BILLING ERROR 2: overage never billed for one enterprise customer for a quarter
                    if acct == unbilled_overage_acct and date(2026, 7, 1) <= m <= date(2026, 9, 1):
                        amount = commit
                else:
                    amount = discounted
                if amount < 0.01:
                    continue
                if (acct, m) in missing:  # BILLING ERROR 3: invoice never generated
                    continue
                n += 1
                issued = add_months(m, 1) + timedelta(days=2)
                status = "paid" if issued < date(2026, 11, 15) else "open"
                if r.random() < 0.03 and status == "paid":
                    status = "PAID"
                self.invoice_rows.append({
                    "invoice_id": f"INV-{20000 + n}",
                    "account_id": acct,
                    "billing_period": m.strftime("%Y-%m"),
                    "invoice_date": issued.isoformat(),
                    "currency": "USD",
                    "amount_usd": f"{round(amount, 2):.2f}",
                    "status": status,
                })
        # BILLING ERROR 4: duplicate invoices. Most were caught and voided; one was not.
        sample = r.sample([i for i in self.invoice_rows if i["billing_period"] < "2026-11"], 4)
        for k, inv in enumerate(sample):
            n += 1
            dup = dict(inv)
            dup["invoice_id"] = f"INV-{20000 + n}"
            dup["status"] = "void" if k < 3 else inv["status"]
            self.invoice_rows.append(dup)

    # ------------------------------------------------------------------ CRM extract
    def crm_rows(self):
        r = self.r
        rows = []
        for a in self.accounts:
            name = a["name"]
            if not a["is_test"]:
                name = name + r.choice(NAME_SUFFIX)
                if r.random() < 0.15:
                    name = name.upper()
                if r.random() < 0.15:
                    name = "  " + name + " "
            created = a["created"]
            fmt = r.random()
            created_raw = created.isoformat() if fmt < 0.6 else (created.strftime("%m/%d/%Y") if fmt < 0.85 else created.strftime("%Y-%m-%d 09:%M:00"))
            if a["is_test"]:
                flag = r.choice(["true", "TRUE", "yes", ""]) if a["account_id"] != "ACC-9002" else ""
            else:
                flag = r.choice(["false", "FALSE", "0", "", "no"])
            seg_raw = r.choice(SEGMENT_RAW[a["segment"]]) if r.random() > 0.04 else ""
            rows.append({
                "account_id": a["account_id"],
                "account_name": name,
                "segment": seg_raw,
                "region": a["region"],
                "sales_owner": a["owner"],
                "created_at": created_raw,
                "is_test_account": flag,
                "merged_into_account_id": "",
                "updated_at": (datetime(2026, 12, 1) + timedelta(hours=r.randint(0, 150))).strftime("%Y-%m-%d %H:%M:%S"),
            })
            if a.get("dup_id"):
                rows.append({
                    "account_id": a["dup_id"],
                    "account_name": a["name"].lower() + " (old)",
                    "segment": "",
                    "region": a["region"],
                    "sales_owner": "",
                    "created_at": (a["created"] + timedelta(days=3)).isoformat(),
                    "is_test_account": "",
                    "merged_into_account_id": a["account_id"],
                    "updated_at": "2026-02-14 10:00:00",
                })
        return rows


def write_csv(path, rows, fields):
    with open(path, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(rows)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "data", "raw"))
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--extract-at", default=None,
                   help="Pretend the extract was taken earlier (YYYY-MM-DD). Same data, fewer rows. "
                        "Used in CI to prove the incremental model gives the same answer as a full rebuild.")
    args = p.parse_args()
    os.makedirs(args.out, exist_ok=True)

    g = Gen(args.seed)
    g.build_accounts()
    g.build_contracts()
    g.build_usage()
    g.build_invoices()

    # shuffle event order a little, like a real append log
    g.r.shuffle(g.events)
    g.events.sort(key=lambda e: e["ingested_at"])

    if args.extract_at:
        cut = args.extract_at
        g.events = [e for e in g.events if e["ingested_at"][:10] < cut]
        g.invoice_rows = [i for i in g.invoice_rows if i["invoice_date"] < cut]
        g.contract_rows = [c for c in g.contract_rows if c["recorded_at"][:10] < cut]

    write_csv(os.path.join(args.out, "crm_accounts.csv"), g.crm_rows(),
              ["account_id", "account_name", "segment", "region", "sales_owner", "created_at",
               "is_test_account", "merged_into_account_id", "updated_at"])
    write_csv(os.path.join(args.out, "contract_changes.csv"), g.contract_rows,
              ["change_id", "contract_id", "account_id", "change_type", "plan_type", "monthly_commit_usd",
               "discount_pct", "term_months", "effective_date", "recorded_at"])
    write_csv(os.path.join(args.out, "usage_events.csv"), g.events,
              ["event_id", "account_id", "product_line", "model_name", "gpu_type", "input_tokens",
               "output_tokens", "gpu_seconds", "event_ts", "ingested_at", "region"])
    write_csv(os.path.join(args.out, "invoices.csv"), g.invoice_rows,
              ["invoice_id", "account_id", "billing_period", "invoice_date", "currency", "amount_usd", "status"])
    print(f"accounts={len(g.accounts)} contracts_changes={len(g.contract_rows)} "
          f"usage_events={len(g.events)} invoices={len(g.invoice_rows)} -> {os.path.abspath(args.out)}")


if __name__ == "__main__":
    main()
