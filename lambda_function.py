import json
import base64
import datetime

def lambda_handler(event, context):
    output = []
    for record in event['records']:
        payload = base64.b64decode(record['data']).decode('utf-8')
        data_json = json.loads(payload)
        
        # Add processing timestamp
        processing_time = datetime.datetime.now(datetime.timezone.utc)
        
        # Create partition keys
        partition_date = processing_time.strftime('%Y-%m-%d')
        country_code = data_json.get('country_code', 'UNKNOWN')
        region = data_json.get('region', 'UNKNOWN')
        
        # Asegurar que processing_date está en el payload
        data_json['processing_date'] = partition_date
        data_json['processing_timestamp'] = processing_time.isoformat()
        
        output_record = {
            'recordId': record['recordId'],
            'result': 'Ok',
            'data': base64.b64encode((json.dumps(data_json) + '\n').encode('utf-8')).decode('utf-8'),
            'metadata': {
                'partitionKeys': {
                    'processing_date': partition_date,
                    'country_code': country_code,
                    'region': region
                }
            }
        }
        output.append(output_record)
    
    return {'records': output}