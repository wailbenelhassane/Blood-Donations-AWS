import boto3
import json
import time
from loguru import logger

# CONFIGURACION
STREAM_NAME = 'blood-donations-stream'
REGION = 'us-east-1'
INPUT_FILE = 'blood_donations.json'

kinesis = boto3.client('kinesis', region_name=REGION)

def load_data(file_path):
    """Carga registros desde archivo JSON Lines"""
    records = []
    with open(file_path, 'r', encoding='utf-8') as f:
        for line in f:
            if line.strip():
                records.append(json.loads(line))
    return records

def run_producer():
    data = load_data(INPUT_FILE)
    records_sent = 0
    
    logger.info(f"Iniciando transmision al stream: {STREAM_NAME}...")
    logger.info(f"Total de registros a enviar: {len(data)}")
    
    # Iterar sobre cada registro de donante
    for registro in data:
        # Estructura del mensaje a enviar
        payload = {
            'donor_id': registro['donor_id'],
            'age': registro['age'],
            'sex': registro['sex'],
            'country_code': registro['country_code'],
            'region': registro['region'],
            'blood_type': registro['blood_type'],
            'is_rare_type': registro['is_rare_type'],
            'smoker': registro['smoker'],
            'bmi': registro['bmi'],
            'chronic_condition_flag': registro['chronic_condition_flag'],
            'eligible_to_donate': registro['eligible_to_donate'],
            'deferral_reason': registro.get('deferral_reason'),
            'preferred_site': registro['preferred_site'],
            'donation_count_last_12m': registro['donation_count_last_12m'],
            'is_regular_donor': registro['is_regular_donor'],
            'years_since_first_donation': registro['years_since_first_donation'],
            'lifetime_donation_count': registro['lifetime_donation_count'],
            'first_donation_year': registro['first_donation_year'],
            'last_donation_date': registro['last_donation_date'],
            'recency_days': registro['recency_days'],
            'donor_age_at_first_donation': registro['donor_age_at_first_donation'],
            'blood_type_country_prevalence': registro['blood_type_country_prevalence'],
            'donation_propensity_score': registro['donation_propensity_score'],
            'eligibility_status': registro['eligibility_status'],
            'as_of_date': registro['as_of_date'],
            'donated_next_6m': registro['donated_next_6m'],
            'next_6m_donation_count': registro['next_6m_donation_count'],
            'processing_timestamp': registro.get('processing_timestamp', ''),
            'processing_date': registro.get('processing_date', '')
        }
        
        # Enviar a Kinesis
        response = kinesis.put_record(
            StreamName=STREAM_NAME,
            Data=json.dumps(payload),
            PartitionKey=registro['country_code']  # Usamos el pais como clave de particion
        )
        
        records_sent += 1
        logger.info(f"Registro enviado al shard {response['ShardId']} con SequenceNumber {response['SequenceNumber']}")
        logger.info(f"Enviado [Donante {registro['donor_id']}]: {registro['country_code']} - {registro['blood_type']} - Elegible: {registro['eligible_to_donate']}")
        
        # PequeAña pausa para simular streaming y no saturar de golpe
        time.sleep(0.1)
    
    logger.info(f"Fin de la transmision. Total registros enviados: {records_sent}")

if __name__ == '__main__':
    run_producer()
