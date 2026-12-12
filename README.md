# Brazilian E-Commerce Analytics

## Descripción del proyecto

El proyecto busca transformar los datos del comercio electrónico brasileño de Olist en información útil para el análisis y la toma de decisiones.

A partir del dataset **Brazilian E-Commerce Public Dataset by Olist**, se desarrollará una solución de datos que permita analizar diferentes aspectos del negocio, como ventas, pedidos, clientes, productos, vendedores, pagos y entregas.

Se utilizará el dataset de Olist como fuente de datos. A partir de sus tablas normalizadas, se realizará un proceso de preparación y transformación de los datos para construir un modelo analítico basado en un **esquema estrella**, optimizado para realizar consultas y análisis.

Posteriormente, la solución se desplegará en AWS.

Se utilizará **PostgreSQL** como motor de base de datos para almacenar el modelo analítico y **Metabase** como herramienta de Business Intelligence (BI) para conectarse a los datos, construir dashboards y visualizar indicadores relevantes del negocio.

---

## Tecnologías utilizadas

- **AWS EC2:** infraestructura de computación en la nube.
- **AWS S3:** almacenamiento privado del dataset (raw) y respaldos.
- **Terraform:** aprovisionamiento y administración de infraestructura como código.
- **AWS CLI:** configuración y autenticación con AWS.
- **Docker:** ejecución de los servicios mediante contenedores.
- **PostgreSQL:** almacenamiento del modelo analítico.
- **pgAdmin:** administración de la base de datos.
- **Metabase:** visualización de datos y construcción de dashboards.
- **Python:** consumo de la API de cotización (BRL/USD) para la carga de tipos de cambio.
- **Git:** control de versiones y obtención del código fuente.