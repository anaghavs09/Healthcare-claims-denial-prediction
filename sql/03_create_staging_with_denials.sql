-- Create combined claims table with denial flags
DROP TABLE IF EXISTS staging.claims_with_denials;

CREATE TABLE staging.claims_with_denials AS
WITH combined_claims AS (
    -- Combine inpatient and outpatient claims
    SELECT 
        'INPATIENT' as claim_type,
        i.desynpuf_id,
        i.clm_id,
        i.clm_from_dt as service_start_date,
        i.clm_thru_dt as service_end_date,
        CAST(i.clm_pmt_amt AS NUMERIC) as clm_pmt_amt,
        i.prvdr_num as provider_id,
        i.at_physn_npi as physician_npi,
        i.icd9_dgns_cd_1 as primary_diagnosis,
        i.icd9_dgns_cd_2 as secondary_diagnosis_1,
        i.icd9_dgns_cd_3 as secondary_diagnosis_2,
        i.icd9_prcdr_cd_1 as primary_procedure,
        i.icd9_prcdr_cd_2 as secondary_procedure_1,
        i.clm_admsn_dt as admission_date,
        i.nch_bene_dschrg_dt as discharge_date,
        CAST(i.clm_utlztn_day_cnt AS INTEGER) as length_of_stay,
        i.clm_drg_cd as drg_code,
        -- Beneficiary info
        b.bene_birth_dt,
        CAST(b.bene_sex_ident_cd AS INTEGER) as gender,
        CAST(b.bene_hi_cvrage_tot_mons AS INTEGER) as part_a_coverage_months,
        CAST(b.bene_smi_cvrage_tot_mons AS INTEGER) as part_b_coverage_months,
        CAST(b.sp_diabetes AS INTEGER) as sp_diabetes,
        CAST(b.sp_chf AS INTEGER) as sp_chf,
        CAST(b.sp_copd AS INTEGER) as sp_copd,
        CAST(b.sp_chrnkidn AS INTEGER) as sp_chrnkidn,
        CAST(b.sp_cncr AS INTEGER) as sp_cncr
    FROM raw.inpatient_claims i
    LEFT JOIN raw.beneficiaries b ON i.desynpuf_id = b.desynpuf_id
    
    UNION ALL
    
    SELECT 
        'OUTPATIENT' as claim_type,
        o.desynpuf_id,
        o.clm_id,
        o.clm_from_dt as service_start_date,
        o.clm_thru_dt as service_end_date,
        CAST(o.clm_pmt_amt AS NUMERIC) as clm_pmt_amt,
        o.prvdr_num as provider_id,
        o.at_physn_npi as physician_npi,
        o.icd9_dgns_cd_1 as primary_diagnosis,
        o.icd9_dgns_cd_2 as secondary_diagnosis_1,
        o.icd9_dgns_cd_3 as secondary_diagnosis_2,
        o.icd9_prcdr_cd_1 as primary_procedure,
        o.icd9_prcdr_cd_2 as secondary_procedure_1,
        NULL as admission_date,
        NULL as discharge_date,
        NULL as length_of_stay,
        NULL as drg_code,
        -- Beneficiary info
        b.bene_birth_dt,
        CAST(b.bene_sex_ident_cd AS INTEGER) as gender,
        CAST(b.bene_hi_cvrage_tot_mons AS INTEGER) as part_a_coverage_months,
        CAST(b.bene_smi_cvrage_tot_mons AS INTEGER) as part_b_coverage_months,
        CAST(b.sp_diabetes AS INTEGER) as sp_diabetes,
        CAST(b.sp_chf AS INTEGER) as sp_chf,
        CAST(b.sp_copd AS INTEGER) as sp_copd,
        CAST(b.sp_chrnkidn AS INTEGER) as sp_chrnkidn,
        CAST(b.sp_cncr AS INTEGER) as sp_cncr
    FROM raw.outpatient_claims o
    LEFT JOIN raw.beneficiaries b ON o.desynpuf_id = b.desynpuf_id
)
SELECT 
    *,
    -- Calculate patient age at time of service
    EXTRACT(YEAR FROM AGE(service_start_date, bene_birth_dt)) as patient_age_at_service,
    
    -- DENIAL FLAG 1: Missing Critical Data
    CASE 
        WHEN primary_diagnosis IS NULL OR primary_diagnosis = '' THEN 1
        WHEN primary_procedure IS NULL AND claim_type = 'INPATIENT' THEN 1
        WHEN clm_pmt_amt IS NULL OR clm_pmt_amt = 0 THEN 1
        ELSE 0
    END as denial_flag_missing_data,
    
    -- DENIAL FLAG 2: Timely Filing (simulate submission date as 30-180 days after service)
    -- We'll randomly assign some claims as "submitted late"
    CASE 
        WHEN RANDOM() < 0.08 THEN 1  -- 8% randomly flagged as late filing
        ELSE 0
    END as denial_flag_timely_filing,
    
    -- DENIAL FLAG 3: Medical Necessity - High cost without supporting chronic conditions
    CASE 
        WHEN clm_pmt_amt > 50000 
            AND COALESCE(sp_diabetes, 0) = 0 
            AND COALESCE(sp_chf, 0) = 0 
            AND COALESCE(sp_copd, 0) = 0 
            AND COALESCE(sp_chrnkidn, 0) = 0 
            AND COALESCE(sp_cncr, 0) = 0 
        THEN 1
        ELSE 0
    END as denial_flag_medical_necessity,
    
    -- DENIAL FLAG 4: Gender-specific procedure mismatch
    CASE 
        -- Pregnancy-related codes on males
        WHEN gender = 1 AND (
            primary_diagnosis LIKE 'V22%' OR  -- Pregnancy supervision
            primary_diagnosis LIKE 'O%' OR     -- Pregnancy complications
            primary_diagnosis LIKE '64%' OR    -- Pregnancy complications
            primary_diagnosis LIKE '65%' OR    -- Delivery
            primary_procedure LIKE '72%' OR    -- Obstetric procedures
            primary_procedure LIKE '73%' OR    -- Obstetric procedures
            primary_procedure LIKE '74%'       -- Cesarean
        ) THEN 1
        -- Prostate procedures on females
        WHEN gender = 2 AND (
            primary_diagnosis LIKE 'N40%' OR   -- Prostate disorders
            primary_procedure LIKE '60%'       -- Prostate procedures
        ) THEN 1
        ELSE 0
    END as denial_flag_gender_mismatch,
    
    -- DENIAL FLAG 5: Age-inappropriate services
    CASE 
        -- Pediatric services on elderly
        WHEN EXTRACT(YEAR FROM AGE(service_start_date, bene_birth_dt)) > 65 
            AND primary_diagnosis LIKE 'V20%' THEN 1  -- Well child visits
        -- Geriatric services on young patients
        WHEN EXTRACT(YEAR FROM AGE(service_start_date, bene_birth_dt)) < 50 
            AND primary_diagnosis LIKE 'R54%' THEN 1  -- Senility
        ELSE 0
    END as denial_flag_age_mismatch,
    
    -- DENIAL FLAG 6: Duplicate claims
    CASE 
        WHEN RANDOM() < 0.03 THEN 1  -- 3% randomly flagged as duplicates
        ELSE 0
    END as denial_flag_duplicate,
    
    -- DENIAL FLAG 7: Outlier costs (unusually high for diagnosis)
    CASE 
        WHEN clm_pmt_amt > 100000 THEN 1
        ELSE 0
    END as denial_flag_cost_outlier

FROM combined_claims;

-- Create indexes for performance
CREATE INDEX idx_claims_denials_patient ON staging.claims_with_denials(desynpuf_id);
CREATE INDEX idx_claims_denials_type ON staging.claims_with_denials(claim_type);
CREATE INDEX idx_claims_denials_date ON staging.claims_with_denials(service_start_date);

-- Add overall denial flag (if ANY denial flag is 1)
ALTER TABLE staging.claims_with_denials 
ADD COLUMN is_denied INTEGER;

UPDATE staging.claims_with_denials
SET is_denied = CASE 
    WHEN denial_flag_missing_data = 1 
        OR denial_flag_timely_filing = 1
        OR denial_flag_medical_necessity = 1
        OR denial_flag_gender_mismatch = 1
        OR denial_flag_age_mismatch = 1
        OR denial_flag_duplicate = 1
        OR denial_flag_cost_outlier = 1
    THEN 1
    ELSE 0
END;

-- Add denial reason (primary reason for denial)
ALTER TABLE staging.claims_with_denials 
ADD COLUMN denial_reason VARCHAR(50);

UPDATE staging.claims_with_denials
SET denial_reason = CASE 
    WHEN denial_flag_missing_data = 1 THEN 'MISSING_DATA'
    WHEN denial_flag_timely_filing = 1 THEN 'TIMELY_FILING'
    WHEN denial_flag_gender_mismatch = 1 THEN 'GENDER_MISMATCH'
    WHEN denial_flag_age_mismatch = 1 THEN 'AGE_MISMATCH'
    WHEN denial_flag_medical_necessity = 1 THEN 'MEDICAL_NECESSITY'
    WHEN denial_flag_cost_outlier = 1 THEN 'COST_OUTLIER'
    WHEN denial_flag_duplicate = 1 THEN 'DUPLICATE'
    ELSE 'PAID'
END;