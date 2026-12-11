# Estado actual y mejoras recomendadas (Datos e Infraestructura AWS)

Documento breve de referencia para coordinar con el equipo antes de la entrega final en AWS.

---

## 1. Estado actual (funcional hoy sin cambios)

- **Origen de los datos:** los 9 archivos CSV de Olist (~122 MB) están dentro del repositorio en `raw_dataset/`.
- **Carga OLTP (`public`):** al clonar o actualizar el repo en la EC2 (`git pull`), el script `scripts/load_oltp.sh` toma `./raw_dataset`, lo copia temporalmente al contenedor `ecommerce_postgres` (`/tmp/olist_data`), ejecuta `01_create_oltp_schema.sql` y `02_load_oltp_data.sql` con `COPY` y luego borra los temporales.
- **Modelo analítico (`olist_olap`):** `scripts/build_olap.sh` ejecuta `04_create_olist_olap.sql`, recreando de forma idempotente las 4 dimensiones (`dim_date`, `dim_product`, `dim_customer`, `dim_seller`) y las 2 tablas de hechos (`fact_sales`, `fact_orders`) con validación automática OLTP vs. OLAP.

---

## 2. Buena práctica recomendada para AWS: migrar datos a S3 + IAM Role

En proyectos reales **no se versionan datasets ni backups en Git** (tal como se aclara en la guía del TP Final). Para implementarlo de forma limpia en AWS:

1. **Crear un bucket S3 privado y un IAM Role** en Terraform:
   - Bucket S3 privado para almacenar `raw_dataset/` (y futuros dumps/respaldos de la API).
   - `aws_iam_role` + `aws_iam_instance_profile` con permiso de **solo lectura (`s3:GetObject`, `s3:ListBucket`)** sobre ese bucket, asignado a la instancia EC2 (sin guardar claves de AWS dentro del servidor).
2. **Subir los CSVs al bucket S3** y sacar `raw_dataset/` del control de versiones agregándolo a `.gitignore`.
3. **Descargar los datos desde S3 en la EC2** agregando este paso al inicio de `scripts/load_oltp.sh` (usando una variable `S3_BUCKET` en `.env`):
   ```bash
   aws s3 sync "s3://${S3_BUCKET}/raw_dataset" ./raw_dataset
   ```
4. **Mantener sin cambios el resto del flujo:** `docker cp` → `COPY` → `scripts/build_olap.sh` → limpieza de temporales.

---

## 3. Recomendación sobre el tamaño de disco (`volume_size`) y recursos en EC2

### Disco EBS (`root_block_device`)

- **Situación actual:** en `infrastructure/terraform/main.tf` no se declara `root_block_device`, por lo que AWS crea la instancia con **8 GiB** por defecto.
- **Riesgo:** entre Amazon Linux 2023 (~2 GB), las imágenes Docker (`postgres:16`, `pgadmin4`, `metabase` ≈ 2,5 GB), los CSVs (~122 MB), las tablas OLTP + OLAP + índices (~1 GB) y eventual swap, **8 GiB quedan muy al límite** y el disco puede llenarse.
- **Recomendación:** subir el disco raíz a **20 GiB (`gp3`)** en `infrastructure/terraform/main.tf` (hasta 30 GiB entra dentro de la capa gratuita de AWS):

```hcl
resource "aws_instance" "project_ec2" {
  # ... configuración existente ...

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }
}
```

### Notas adicionales breves para coordinar con el grupo.

- **Memoria RAM (`t3.small` = 2 GB):** limitar la JVM de Metabase en `docker/docker-compose.yml` (`JAVA_TOOL_OPTIONS: "-Xmx768m"`) y configurar un archivo de swap de 2 GB en la EC2 para evitar caídas por falta de memoria.
- **Seguridad en `security_group.tf`:** restringir el puerto `8080` (pgAdmin) a las IPs del equipo, dejando `0.0.0.0/0` únicamente en el puerto `4000` (Metabase).
