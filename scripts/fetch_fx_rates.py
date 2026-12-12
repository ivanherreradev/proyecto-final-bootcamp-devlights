#!/usr/bin/env python3
"""
fetch_fx_rates.py
Descarga la serie histórica oficial de cotizaciones PTAX (BRL/USD) desde la
API pública Olinda del Banco Central de Brasil (sin API key ni dependencias
externas: usa únicamente la biblioteca estándar de Python 3).

Uso:
    python3 scripts/fetch_fx_rates.py --output ./tmp_bcb_ptax.csv
"""

import argparse
import csv
import json
import sys
import urllib.error
import urllib.request

# Rango de fechas en formato MM-DD-YYYY requerido por la API Olinda del BCB.
# Arrancamos el 01-09-2016 (3 días antes de la primera compra de Olist el
# domingo 04-09-2016) para garantizar un día hábil previo en el forward-fill.
DEFAULT_START_DATE = "09-01-2016"
DEFAULT_END_DATE = "10-31-2018"


def build_bcb_url(start_date: str, end_date: str) -> str:
    return (
        "https://olinda.bcb.gov.br/olinda/servico/PTAX/versao/v1/odata/"
        "CotacaoDolarPeriodo(dataInicial=@dataInicial,dataFinalCotacao=@dataFinalCotacao)"
        f"?@dataInicial='{start_date}'&@dataFinalCotacao='{end_date}'&$format=json"
    )


def fetch_ptax_rates(start_date: str, end_date: str):
    url = build_bcb_url(start_date, end_date)
    req = urllib.request.Request(url, headers={"User-Agent": "OlistBootcampETL/1.0"})

    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            if resp.status != 200:
                raise RuntimeError(f"Error HTTP inesperado del BCB: {resp.status}")
            payload = json.loads(resp.read().decode("utf-8"))
    except urllib.error.URLError as exc:
        raise RuntimeError(f"No se pudo conectar con la API del BCB: {exc}") from exc

    records = payload.get("value", [])
    if not records:
        raise RuntimeError("La API del BCB no devolvió cotizaciones para el rango solicitado.")

    # Deduplicamos por fecha conservando la última cotización publicada ese día
    by_date = {}
    for item in records:
        ts = item["dataHoraCotacao"]
        rate_date = ts[:10]  # YYYY-MM-DD
        by_date[rate_date] = {
            "rate_date": rate_date,
            "buy_rate": f"{float(item['cotacaoCompra']):.4f}",
            "sell_rate": f"{float(item['cotacaoVenda']):.4f}",
            "quote_timestamp": ts,
            "source": "BCB_PTAX",
        }

    return [by_date[d] for d in sorted(by_date.keys())]


def write_csv(rows, output_path: str) -> None:
    fieldnames = ["rate_date", "buy_rate", "sell_rate", "quote_timestamp", "source"]
    with open(output_path, "w", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Descarga cotizaciones históricas BRL/USD (PTAX) del Banco Central de Brasil."
    )
    parser.add_argument("--start", default=DEFAULT_START_DATE, help="Fecha inicio MM-DD-YYYY")
    parser.add_argument("--end", default=DEFAULT_END_DATE, help="Fecha fin MM-DD-YYYY")
    parser.add_argument("--output", default="tmp_bcb_ptax.csv", help="Ruta del CSV de salida")
    args = parser.parse_args()

    print(f"Consultando API PTAX del Banco Central de Brasil ({args.start} a {args.end})...")
    rows = fetch_ptax_rates(args.start, args.end)
    write_csv(rows, args.output)
    print(
        f"Descargados {len(rows)} días hábiles "
        f"({rows[0]['rate_date']} a {rows[-1]['rate_date']}) -> {args.output}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
