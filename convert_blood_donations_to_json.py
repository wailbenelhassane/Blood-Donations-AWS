import csv
import json
from datetime import datetime, timedelta
import random

def convert_csv_to_json(input_csv, output_json, max_records=10000):
    """
    Convierte CSV de donaciones de sangre a formato JSON compatible con Kinesis
    y limita a max_records registros
    """
    records = []
    
    with open(input_csv, 'r', encoding='utf-8') as csvfile:
        reader = csv.DictReader(csvfile)
        
        for i, row in enumerate(reader):
            if i >= max_records:
                break
            
            # Convertir el registro a formato JSON con tipos correctos
            record = {
                'donor_id': int(row['donor_id']),
                'age': int(row['age']),
                'sex': row['sex'],
                'country_code': row['country_code'],
                'region': row['region'],
                'blood_type': row['blood_type'],
                'is_rare_type': int(row['is_rare_type']),
                'smoker': int(row['smoker']),
                'bmi': float(row['bmi']),
                'chronic_condition_flag': int(row['chronic_condition_flag']),
                'eligible_to_donate': int(row['eligible_to_donate']),
                'deferral_reason': row['deferral_reason'] if row['deferral_reason'] else None,
                'preferred_site': row['preferred_site'],
                'donation_count_last_12m': int(row['donation_count_last_12m']),
                'is_regular_donor': int(row['is_regular_donor']),
                'years_since_first_donation': int(row['years_since_first_donation']),
                'lifetime_donation_count': int(row['lifetime_donation_count']),
                'first_donation_year': int(row['first_donation_year']),
                'last_donation_date': row['last_donation_date'],
                'recency_days': int(row['recency_days']),
                'donor_age_at_first_donation': int(row['donor_age_at_first_donation']),
                'blood_type_country_prevalence': float(row['blood_type_country_prevalence']),
                'donation_propensity_score': float(row['donation_propensity_score']),
                'eligibility_status': row['eligibility_status'],
                'as_of_date': row['as_of_date'],
                'donated_next_6m': int(row['donated_next_6m']),
                'next_6m_donation_count': int(row['next_6m_donation_count']),
                # Agregar timestamp de procesamiento
                'processing_timestamp': datetime.now().isoformat(),
                'processing_date': datetime.now().strftime('%Y-%m-%d')
            }
            
            records.append(record)
    
    # Guardar como JSON Lines (cada lA-nea es un JSON)
    with open(output_json, 'w', encoding='utf-8') as jsonfile:
        for record in records:
            jsonfile.write(json.dumps(record) + '\n')
    
    print(f"Convertidos {len(records)} registros a {output_json}")
    
    # EstadA-sticas
    print("\n=== EstadA-sticas ===")
    print(f"Total registros: {len(records)}")
    print(f"Regiones A§nicas: {len(set(r['region'] for r in records))}")
    print(f"PaA-ses A§nicos: {len(set(r['country_code'] for r in records))}")
    print(f"Tipos de sangre A§nicos: {len(set(r['blood_type'] for r in records))}")
    
    return records

if __name__ == "__main__":
    # Convertir el archivo
    records = convert_csv_to_json(
        'blood_donations.csv', 
        'blood_donations.json', 
        max_records=10000
    )
    
    print("\nArchivo JSON creado exitosamente!")
    print("Primeros 3 registros:")
    for i, record in enumerate(records[:3]):
        print(f"\nRegistro {i+1}:")
        print(json.dumps(record, indent=2))
