"""Write docs/lineage.mmd (a Mermaid diagram) from dbt's target/manifest.json. Run after `dbt parse`."""
import json
import os

root = os.path.join(os.path.dirname(__file__), "..")
m = json.load(open(os.path.join(root, "target", "manifest.json")))
nodes = {}
for uid, n in list(m["nodes"].items()) + list(m["sources"].items()):
    if n["resource_type"] not in ("model", "seed", "source", "snapshot") or n["name"] == "metricflow_time_spine":
        continue
    name = f'{n["source_name"]}.{n["name"]}' if n["resource_type"] == "source" else n["name"]
    nodes[uid] = (name, n["resource_type"], n.get("fqn", []))

edges = set()
for uid, n in m["nodes"].items():
    if uid in nodes:
        for dep in n.get("depends_on", {}).get("nodes", []):
            if dep in nodes:
                edges.add((dep, uid))


def css_class(uid):
    _, kind, fqn = nodes[uid]
    if kind in ("source", "seed", "snapshot"):
        return {"source": "src", "seed": "seed", "snapshot": "snap"}[kind]
    for layer in ("staging", "intermediate", "core", "finance", "product", "audit"):
        if layer in fqn:
            return layer
    return "other"


ids = {uid: nodes[uid][0].replace(".", "__") for uid in nodes}
lines = ["flowchart LR"]
lines += [f'  {ids[u]}["{nodes[u][0]}"]:::{css_class(u)}' for u in sorted(nodes, key=lambda u: nodes[u][0])]
lines += [f"  {ids[a]} --> {ids[b]}" for a, b in sorted(edges)]
lines += [
    "  classDef src fill:#f6d5b0,stroke:#b5651d,color:#222",
    "  classDef seed fill:#e8e1f5,stroke:#6a4c93,color:#222",
    "  classDef snap fill:#eeeeee,stroke:#777,color:#222",
    "  classDef staging fill:#d6ecff,stroke:#2b6cb0,color:#222",
    "  classDef intermediate fill:#c6efce,stroke:#2f855a,color:#222",
    "  classDef core fill:#ffe9a8,stroke:#b7791f,color:#222",
    "  classDef finance fill:#ffd1d1,stroke:#c53030,color:#222",
    "  classDef product fill:#ffd1d1,stroke:#c53030,color:#222",
    "  classDef audit fill:#e2e8f0,stroke:#4a5568,color:#222",
]
os.makedirs(os.path.join(root, "docs"), exist_ok=True)
open(os.path.join(root, "docs", "lineage.mmd"), "w").write("\n".join(lines) + "\n")
print(f"{len(nodes)} nodes, {len(edges)} edges -> docs/lineage.mmd")
