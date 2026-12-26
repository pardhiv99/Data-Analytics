"""
risk_alert.py - weekly delinquency / high-risk watchlist (Pandas, NumPy, Matplotlib + built-ins only).

Usage:   python risk_alert.py                      (reads loans_clean.csv, writes to ./output)
         python risk_alert.py --input new_file.csv --outdir output_week2

High-risk rule (applied to OPEN loans only: Current + delinquent):
    status is Late (31-120 days)   OR   grade is E, F or G with PTI above 15%
Amount at risk = funded_amount of the flagged loans.
Nothing is hard-coded to one file: run it again on a new CSV with the same columns and every output refreshes.
"""
import argparse
import sys
from datetime import date
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd

REQUIRED = ["loan_id", "loan_status", "funded_amount", "installment", "grade", "state"]
OPEN_STATUSES = ["current", "in grace period", "late (16-30 days)", "late (31-120 days)"]
SEVERITY = {"late (31-120 days)": 4, "late (16-30 days)": 3, "in grace period": 2, "current": 1}
BAD = ["charged off", "default"]
RESOLVED = ["fully paid"] + BAD
PTI_LIMIT = 0.15


def load(path):
    df = pd.read_csv(path, low_memory=False)
    df.columns = [c.strip().lower() for c in df.columns]
    missing = [c for c in REQUIRED if c not in df.columns]
    if missing:
        sys.exit(f"Input file is missing required columns: {missing}")
    df["status_key"] = df["loan_status"].astype(str).str.strip().str.lower()
    df["grade"] = df["grade"].astype(str).str.strip().str.upper()
    if "pti" not in df.columns:
        if "annual_inc" not in df.columns:
            sys.exit("Need either a pti column or annual_inc to compute it.")
        df["pti"] = np.where(df["annual_inc"] > 0, df["installment"] * 12 / df["annual_inc"], np.nan)
    return df


def build_watchlist(df):
    open_loans = df[df["status_key"].isin(OPEN_STATUSES)].copy()
    late = open_loans["status_key"] == "late (31-120 days)"
    subprime_pti = open_loans["grade"].isin(list("EFG")) & (open_loans["pti"] > PTI_LIMIT)
    flagged = open_loans[late | subprime_pti].copy()
    flagged["reason"] = np.select(
        [late[flagged.index] & subprime_pti[flagged.index], late[flagged.index]],
        ["Late 31-120 + grade E-G with PTI>15%", "Late 31-120"],
        default="Grade E-G with PTI>15%",
    )
    flagged["severity"] = flagged["status_key"].map(SEVERITY)
    flagged = flagged.sort_values(["severity", "funded_amount"], ascending=[False, False])
    return open_loans, flagged


def pct(x):
    return f"{x * 100:.1f}%"


def grade_benchmark(df):
    res = df[df["status_key"].isin(RESOLVED)]
    if res.empty:
        return pd.Series(dtype=float)
    return res.groupby("grade")["status_key"].apply(lambda s: s.isin(BAD).mean())


def write_outputs(df, open_loans, flagged, outdir, top_n):
    outdir.mkdir(parents=True, exist_ok=True)
    keep = [c for c in ["loan_id", "customer_id", "state", "grade", "loan_status", "funded_amount", "installment",
                        "pti", "purpose", "reason", "severity"] if c in flagged.columns]
    flagged[keep].to_csv(outdir / "high_risk_watchlist.csv", index=False)

    total_amt = flagged["funded_amount"].sum()
    by_state = flagged.groupby("state")["funded_amount"].agg(loans="count", amount="sum").sort_values("amount", ascending=False)
    by_grade = flagged.groupby("grade")["funded_amount"].agg(loans="count", amount="sum").sort_index()
    by_status = flagged.groupby("loan_status")["funded_amount"].agg(loans="count", amount="sum").sort_values("amount", ascending=False)
    bench = grade_benchmark(df)

    def block(t, label):
        lines = [f"{label:<28}{'Loans':>8}{'Amount at risk ($)':>22}"]
        for k, r in t.iterrows():
            lines.append(f"{str(k):<28}{int(r['loans']):>8,}{r['amount']:>22,.0f}")
        return "\n".join(lines)

    summary = [f"RISK SUMMARY - generated {date.today():%d %b %Y}",
               f"Open loans reviewed: {len(open_loans):,}",
               f"High-risk loans flagged: {len(flagged):,} ({pct(len(flagged) / max(len(open_loans), 1))} of open loans)",
               f"Amount at risk: ${total_amt:,.0f}", "",
               "Rule: Late (31-120 days), OR grade E-G with PTI above 15% (open loans only).", "",
               block(by_status, "By status"), "", block(by_grade, "By grade"), "",
               block(by_state.head(top_n), f"By state (top {top_n})")]

    bench_txt = ", ".join(f"{g} {pct(v)}" for g, v in bench.items()) or "not available in this file"
    state_txt = "; ".join(f"{s}: {int(r.loans):,} loans, ${r.amount:,.0f}" for s, r in by_state.head(top_n).iterrows())
    status_txt = "; ".join(f"{s}: {int(r.loans):,} loans, ${r.amount:,.0f}" for s, r in by_status.iterrows())
    grade_txt = "; ".join(f"grade {g}: {int(r.loans):,} loans, ${r.amount:,.0f}" for g, r in by_grade.iterrows())
    prompt = f"""You are a senior loan officer at a consumer finance lender. Write a weekly delinquency alert for the loan-officer team.

Definitions: a high-risk loan is an open loan that is Late (31-120 days), OR graded E-G with payment-to-income (PTI) above 15%. Amount at risk is the funded amount of those loans. Bad-loan rate = (Charged Off + Default) / resolved loans.

Portfolio benchmark, bad-loan rate by grade: {bench_txt}.

This week's totals (aggregated, no customer data):
- High-risk loans: {len(flagged):,} of {len(open_loans):,} open loans; amount at risk ${total_amt:,.0f}.
- By status: {status_txt}.
- By grade: {grade_txt}.
- Top {top_n} states by amount at risk: {state_txt}.

Rules: use only the numbers above. Do not invent figures or causes. Write at most 120 words: one headline sentence, then three numbered actions for loan officers, naming specific states or statuses."""
    summary += ["", "=" * 70, "READY-TO-PASTE LLM PROMPT", "=" * 70, prompt]
    (outdir / "risk_summary.txt").write_text("\n".join(summary), encoding="utf-8")

    top = by_state.head(top_n).iloc[::-1]
    fig, ax = plt.subplots(figsize=(8, 5))
    ax.barh(top.index, top["amount"] / 1e6, color="#118DFF")
    for i, v in enumerate(top["amount"] / 1e6):
        ax.text(v, i, f" ${v:.1f}M", va="center", fontsize=8)
    ax.set_xlabel("Amount at risk ($ million)")
    ax.set_title(f"High-risk loans: top {len(top)} states by amount at risk")
    ax.spines[["top", "right"]].set_visible(False)
    fig.tight_layout()
    fig.savefig(outdir / "risk_by_state.png", dpi=150)
    plt.close(fig)
    return total_amt


def main():
    ap = argparse.ArgumentParser(description="Build the high-risk loan watchlist, summary and chart.")
    ap.add_argument("--input", default="loans_clean.csv")
    ap.add_argument("--outdir", default="output")
    ap.add_argument("--top", type=int, default=10, help="number of states in the summary and chart")
    a = ap.parse_args()
    df = load(a.input)
    open_loans, flagged = build_watchlist(df)
    if flagged.empty:
        print("No high-risk loans found in this file; writing empty outputs.")
    total = write_outputs(df, open_loans, flagged, Path(a.outdir), a.top)
    print(f"Open loans: {len(open_loans):,} | flagged: {len(flagged):,} | amount at risk: ${total:,.0f}")
    print(f"Outputs written to {Path(a.outdir).resolve()}")


if __name__ == "__main__":
    main()
