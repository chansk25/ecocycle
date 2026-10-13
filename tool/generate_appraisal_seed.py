"""Convert the October 2026 iTworld phone/tablet price PDF to a Supabase seed.

Usage: python tool/generate_appraisal_seed.py path/to/source.pdf
The source is a trade-in credit ceiling, not a cash offer. EcoCycle's A-D
buyback estimates are calculated separately by appraisal_setup.sql.
"""

from __future__ import annotations

import sys
from collections import Counter, defaultdict
from pathlib import Path

import pdfplumber


SOURCE_URL = "https://www.itworld.com.my/pdf/trade-in/iTworld%20Trade-in_Oct%202026.pdf"
OUTPUT = Path(__file__).resolve().parents[1] / "supabase" / "appraisal_catalog_seed.sql"


def field(words: list[dict], left: float, right: float) -> str:
    return " ".join(word["text"] for word in words if left <= word["x0"] < right).strip()


def extract(source: Path) -> list[tuple[int, str, str, str, str, int]]:
    rows = []
    with pdfplumber.open(source) as pdf:
        for page_number, page in enumerate(pdf.pages, 1):
            lines = defaultdict(list)
            for word in page.extract_words():
                lines[round(word["top"], 1)].append(word)
            for words in lines.values():
                words.sort(key=lambda word: word["x0"])
                category = field(words, 0, 110)
                if category not in ("Smartphone", "Tablet"):
                    continue
                device_id = field(words, 110, 202).replace(",", "")
                brand = field(words, 202, 300)
                model = field(words, 300, 600)
                capacity = field(words, 600, 690)
                price = field(words, 690, 842).replace(",", "")
                if not (device_id.isdigit() and brand and model and capacity and price.isdigit()):
                    raise ValueError(f"Unable to parse page {page_number}: {words}")
                rows.append((int(device_id), category, brand, model, capacity, int(price)))
    if len(rows) != 2714 or len({row[0] for row in rows}) != len(rows):
        raise ValueError("Expected exactly 2,714 unique smartphone/tablet configurations")
    return rows


def sql_literal(value: str) -> str:
    return "'" + value.replace("'", "''") + "'"


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python tool/generate_appraisal_seed.py path/to/source.pdf")
    rows = extract(Path(sys.argv[1]))
    lines = [
        "-- Run after appraisal_setup.sql. Re-running updates source prices without changing active flags.",
        "-- October 2026 trade-in credit ceilings, used only as FYP prototype buyback anchors.",
        f"-- Source: {SOURCE_URL}",
        "begin;",
    ]
    for start in range(0, len(rows), 250):
        chunk = rows[start : start + 250]
        lines.append(
            "insert into public.appraisal_price_reference "
            "(reference_id, category, brand, model, capacity, trade_in_reference_rm, source_month, source_url) values"
        )
        values = []
        for device_id, category, brand, model, capacity, price in chunk:
            values.append(
                f"({device_id}, {sql_literal(category)}, {sql_literal(brand)}, "
                f"{sql_literal(model)}, {sql_literal(capacity)}, {price}, "
                f"'2026-10-01', {sql_literal(SOURCE_URL)})"
            )
        lines.append(",\n".join(values))
        lines.append(
            "on conflict (reference_id) do update set "
            "category = excluded.category, brand = excluded.brand, "
            "model = excluded.model, capacity = excluded.capacity, "
            "trade_in_reference_rm = excluded.trade_in_reference_rm, "
            "source_month = excluded.source_month, source_url = excluded.source_url;"
        )
    lines.extend(["commit;", ""])
    OUTPUT.write_text("\n".join(lines), encoding="utf-8")
    print(f"Wrote {len(rows)} rows to {OUTPUT}: {Counter(row[1] for row in rows)}")


if __name__ == "__main__":
    main()
