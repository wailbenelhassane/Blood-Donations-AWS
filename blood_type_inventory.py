# blood_type_inventory.py
import sys
import logging
from pyspark.context import SparkContext
from awsglue.context import GlueContext
from awsglue.utils import getResolvedOptions
from pyspark.sql.functions import col, sum as spark_sum, avg, count, when
from awsglue.dynamicframe import DynamicFrame

logging.basicConfig(level=logging.INFO, format='%(asctime)s - %(levelname)s - %(message)s')
logger = logging.getLogger(__name__)

def main():
    args = getResolvedOptions(sys.argv, ['database', 'table', 'output_path'])
    database = args['database']
    table = args['table']
    output_path = args['output_path']
    
    logger.info(f"Database: {database}, Table: {table}, Output: {output_path}")
    
    sc = SparkContext()
    glueContext = GlueContext(sc)
    
    # Leer desde Glue Catalog usando GlueContext
    dynamic_frame = glueContext.create_dynamic_frame.from_catalog(
        database=database,
        table_name=table
    )
    
    # Convertir a Spark DataFrame
    df = dynamic_frame.toDF()
    df.printSchema()
    logger.info(f"Registros leidos: {df.count()}")
    
    # Agregación por tipo de sangre, región y fecha
    inventory_df = df.groupBy("processing_date", "blood_type", "region") \
        .agg(
            count("donor_id").alias("total_donors"),
            spark_sum("eligible_to_donate").alias("eligible_donors"),
            spark_sum("is_rare_type").alias("rare_type_donors"),
            avg("blood_type_country_prevalence").alias("avg_prevalence"),
            spark_sum("donated_next_6m").alias("predicted_donations_6m"),
            avg("donation_propensity_score").alias("avg_propensity_score"),
            spark_sum("is_regular_donor").alias("regular_donors"),
            avg("donation_count_last_12m").alias("avg_donations_12m"),
            spark_sum(when(col("smoker") == 1, 1).otherwise(0)).alias("smokers_count"),
            spark_sum(when(col("chronic_condition_flag") == 1, 1).otherwise(0)).alias("chronic_conditions"),
            avg("age").alias("avg_age"),
            avg("bmi").alias("avg_bmi")
        ) \
        .orderBy("processing_date", "blood_type", "region")
    
    output_dynamic_frame = DynamicFrame.fromDF(inventory_df, glueContext, "output")
    
    logger.info(f"Registros agregados: {output_dynamic_frame.count()}")
    
    # Escribir usando GlueContext
    glueContext.write_dynamic_frame.from_options(
        frame=output_dynamic_frame,
        connection_type="s3",
        connection_options={
            "path": output_path,
            "partitionKeys": ["processing_date", "blood_type"]
        },
        format="parquet",
        format_options={"compression": "snappy"}
    )
    
    logger.info(f"Completado. Registros de inventario: {inventory_df.count()}")

if __name__ == "__main__":
    main()