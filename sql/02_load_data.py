import pandas as pd
from sqlalchemy import create_engine
import os

# Database connection
DATABASE_URL = "postgresql://anaghavs@localhost:5432/healthcare_claims"
engine = create_engine(DATABASE_URL)

# Path to your raw data
DATA_DIR = "data/raw"

print("Loading data into PostgreSQL...")

# 1. Load Beneficiaries
print("\n1. Loading beneficiaries...")
beneficiaries = pd.read_csv(
    f"{DATA_DIR}/DE1_0_2008_Beneficiary_Summary_File_Sample_2.csv",
    dtype=str  # Read everything as string first
)

# Convert date columns
date_cols = ['BENE_BIRTH_DT', 'BENE_DEATH_DT']
for col in date_cols:
    if col in beneficiaries.columns:
        beneficiaries[col] = pd.to_datetime(beneficiaries[col], format='%Y%m%d', errors='coerce')

# Convert column names to lowercase
beneficiaries.columns = beneficiaries.columns.str.lower()

# Load to database
beneficiaries.to_sql('beneficiaries', engine, schema='raw', if_exists='replace', index=False, method='multi', chunksize=1000)
print(f"✓ Loaded {len(beneficiaries):,} beneficiaries")

# 2. Load Inpatient Claims
print("\n2. Loading inpatient claims...")
inpatient = pd.read_csv(
    f"{DATA_DIR}/DE1_0_2008_to_2010_Inpatient_Claims_Sample_2.csv",
    dtype=str
)

# Convert date columns
date_cols = ['CLM_FROM_DT', 'CLM_THRU_DT', 'CLM_ADMSN_DT', 'NCH_BENE_DSCHRG_DT']
for col in date_cols:
    if col in inpatient.columns:
        inpatient[col] = pd.to_datetime(inpatient[col], format='%Y%m%d', errors='coerce')

inpatient.columns = inpatient.columns.str.lower()
inpatient.to_sql('inpatient_claims', engine, schema='raw', if_exists='replace', index=False, method='multi', chunksize=1000)
print(f"✓ Loaded {len(inpatient):,} inpatient claims")

# 3. Load Outpatient Claims
print("\n3. Loading outpatient claims...")
outpatient = pd.read_csv(
    f"{DATA_DIR}/DE1_0_2008_to_2010_Outpatient_Claims_Sample_2.csv",
    dtype=str
)

date_cols = ['CLM_FROM_DT', 'CLM_THRU_DT']
for col in date_cols:
    if col in outpatient.columns:
        outpatient[col] = pd.to_datetime(outpatient[col], format='%Y%m%d', errors='coerce')

outpatient.columns = outpatient.columns.str.lower()
outpatient.to_sql('outpatient_claims', engine, schema='raw', if_exists='replace', index=False, method='multi', chunksize=1000)
print(f"✓ Loaded {len(outpatient):,} outpatient claims")

print("\n✅ All data loaded successfully!")
print("\nQuick stats:")
print(f"- Total patients: {len(beneficiaries):,}")
print(f"- Inpatient claims: {len(inpatient):,}")
print(f"- Outpatient claims: {len(outpatient):,}")
print(f"- Total claims: {len(inpatient) + len(outpatient):,}")