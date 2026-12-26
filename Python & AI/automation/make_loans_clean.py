"""Builds loans_clean.csv from loan.csv, customer.csv and state_region.csv (Pandas + NumPy only)."""
import sys
import numpy as np
import pandas as pd

folder = sys.argv[1] if len(sys.argv) > 1 else "."
loan = pd.read_csv(f"{folder}/loan.csv", low_memory=False)
cust = pd.read_csv(f"{folder}/customer.csv", low_memory=False)
reg = pd.read_csv(f"{folder}/state_region.csv")

d = loan.merge(cust, on="customer_id").merge(reg[["state", "region"]], on="state", how="left")
d["term_months"] = d["term"].str.strip().str.split().str[0].astype(int)
d["issue_date"] = pd.to_datetime("01-" + d["issue_d"].str.strip(), format="%d-%b-%y").dt.strftime("%Y-%m-%d")
d["issue_year"] = d["issue_year"].astype(int)
d["pti"] = np.where(d["annual_inc"] > 0, (d["installment"] * 12 / d["annual_inc"]).round(4), np.nan)
cols = ["loan_id", "customer_id", "loan_status", "loan_amount", "funded_amount", "term_months", "int_rate",
        "installment", "grade", "issue_date", "issue_year", "state", "region", "purpose", "annual_inc", "pti",
        "home_ownership", "verification_status", "emp_length"]
d[cols].to_csv(f"{folder}/loans_clean.csv", index=False)
print("loans_clean.csv written:", len(d), "rows")
