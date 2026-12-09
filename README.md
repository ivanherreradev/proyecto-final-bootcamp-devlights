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
- **Terraform:** aprovisionamiento y administración de infraestructura como código.
- **AWS CLI:** configuración y autenticación con AWS.
- **Docker:** ejecución de los servicios mediante contenedores.
- **PostgreSQL:** almacenamiento del modelo analítico.
- **pgAdmin:** administración de la base de datos.
- **Metabase:** visualización de datos y construcción de dashboards.
- **Git:** control de versiones y obtención del código fuente.

---

# Levantar la infraestructura en tu propia cuenta de AWS

Para desplegar la infraestructura es necesario usar su propia cuenta de AWS y sus propias credenciales.

De esta manera, cada persona tendrá sus propios recursos de AWS, sin compartir credenciales ni archivos de estado de Terraform.

## 1. Instalar las herramientas necesarias

Antes de comenzar, es necesario instalar:

- [Terraform](https://developer.hashicorp.com/terraform/install)
- [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
- [Git](https://git-scm.com/downloads)

### Instalación en Windows

Descargar e instalar Terraform y AWS CLI desde sus sitios oficiales:

- [Descargar Terraform para Windows](https://developer.hashicorp.com/terraform/install)
- [Descargar AWS CLI para Windows](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)

Se recomienda utilizar **Git Bash** o **WSL** para ejecutar los comandos Bash y scripts `.sh` del proyecto.

Una vez instaladas las herramientas, comprobar que funcionan:

```bash
terraform -version
aws --version
git --version
```

## 2. Crear credenciales de AWS CLI

Terraform utilizará las credenciales configuradas mediante AWS CLI en la computadora de cada integrante.

Para generarlas:

1. Ingresar a la consola de AWS.
2. Dirigirse a **IAM → Users**.
3. Seleccionar el usuario que tenga los permisos necesarios para administrar los recursos del proyecto.
4. Entrar en **Security credentials**.
5. Buscar la sección **Access keys**.
6. Seleccionar **Create access key**.
7. Elegir el caso de uso correspondiente a la CLI y generar las credenciales.
8. Descargar o guardar las credenciales en un lugar seguro.

**Importante:** AWS muestra la Secret Access Key una sola vez. No la compartas ni la subas al repositorio.

### Configurar AWS CLI

Ejecutar:

```bash
aws configure
```

Ingresar los siguientes valores:

```text
AWS Access Key ID: TU_ACCESS_KEY
AWS Secret Access Key: TU_SECRET_KEY
Default region name: us-east-1
Default output format: json
```

Para comprobar que la autenticación funciona correctamente:

```bash
aws sts get-caller-identity
```

Si el comando devuelve información de tu cuenta y usuario de IAM, la configuración fue exitosa.

## 3. Clonar el repositorio

Clonar el repositorio del proyecto:

```bash
git clone https://github.com/ivanherreradev/proyecto-final-bootcamp-devlights.git

cd proyecto-final-bootcamp-devlights
```

## 4. Configurar las variables de Terraform

Terraform permite que cada integrante configure su propia infraestructura sin modificar el código principal.

Elegir la región, tipo de instancia, IP pública autorizada para SSH y clave pública SSH.

Primero, copiar el archivo de ejemplo:

```bash
cp infrastructure/terraform/terraform.tfvars.example \
   infrastructure/terraform/terraform.tfvars
```

Luego, abrir `terraform.tfvars` y completar los valores correspondientes:

```hcl
aws_region      = "us-east-1"
instance_type   = "t3.small"
project_name    = "proyecto-final-btcmp-devlights"
ssh_allowed_cidr = "YOUR_PUBLIC_IP/32"
public_key_path = "~/.ssh/ecommerce-aws.pub"
```

- **aws_region:** región de AWS donde se crearán los recursos.
- **instance_type:** tipo de instancia EC2.
- **ssh_allowed_cidr:** IP pública desde la cual se permitirá la conexión SSH. Se debe utilizar el formato `IP/32`.
- **public_key_path:** ruta de la clave pública SSH.

El archivo `terraform.tfvars` es personal y no debe subirse al repositorio.

## 5. Generar una clave SSH

Se deberá generar su propio par de claves SSH para conectarse a su instancia EC2.

Ejecutar:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/olist-aws
```

El comando generará dos archivos:

- `olist-aws`: clave privada.
- `olist-aws.pub`: clave pública.

Guardar la clave privada de forma segura y no compartirla.

El comando mostrará la ubicación donde se guardaron los archivos. Esa ruta debe utilizarse en la variable `public_key_path`, agregando `.pub` para indicar la clave pública.

Por ejemplo:

```hcl
public_key_path = "~/.ssh/olist-aws.pub"
```

En Windows, si se utiliza Git Bash o WSL, la ruta dependerá del entorno donde se genere la clave. Es importante que Terraform pueda acceder a ella.

## 6. Crear la infraestructura en AWS

Desde la raíz del repositorio, otorgar permisos de ejecución a los scripts:

```bash
chmod +x scripts/*.sh
```

Ejecutar el script de despliegue:

```bash
./scripts/deploy_infrastructure.sh
```

Este proceso inicializará Terraform, validará la configuración y solicitará confirmación antes de crear los recursos.

Al finalizar, Terraform mostrará los datos de la infraestructura creada, incluida la IP pública de la instancia EC2.

**Importante:** guardar la IP pública de la instancia, ya que será necesaria para conectarse por SSH y acceder a los servicios.

## 7. Conectarse a EC2 y clonar el repositorio

Utilizar la IP pública obtenida en el paso anterior:

```bash
ssh -i ~/.ssh/olist-aws ec2-user@IP_PUBLICA
```

Una vez conectados a la instancia EC2, instalar Git:

```bash
sudo dnf install git -y
```

Crear el directorio de trabajo y clonar el repositorio:

```bash
mkdir -p ~/workspaces

cd ~/workspaces

git clone https://github.com/ivanherreradev/proyecto-final-bootcamp-devlights.git

cd proyecto-final-bootcamp-devlights
```

## 8. Instalar Docker

Desde el directorio raíz del proyecto, ejecutar:

```bash
chmod +x scripts/*.sh

./scripts/install_docker.sh
```

El script instalará Docker y Docker Compose, habilitará el servicio y agregará el usuario `ec2-user` al grupo de Docker.

**Importante:** después de la instalación, cerrar la sesión SSH y volver a conectarse para que se apliquen los permisos del grupo.

## 9. Configurar las variables de entorno y levantar los contenedores

Crear el archivo `.env` a partir del ejemplo:

```bash
cp .env.example .env
```

Editar el archivo:

```bash
nano .env
```

Completar las variables de entorno, especialmente las contraseñas de PostgreSQL y pgAdmin.

Para guardar los cambios en nano:

1. `Ctrl + O` para guardar.
2. `Enter` para confirmar el nombre del archivo.
3. `Ctrl + X` para salir.

Una vez configurado el archivo, ejecutar:

```bash
./scripts/deploy_containers.sh
```

Este script levantará los servicios definidos en Docker Compose.

Para comprobar que los contenedores están activos:

```bash
docker ps -a
```

También se pueden consultar los logs de cada servicio:

```bash
docker logs ecommerce_postgres
docker logs ecommerce_pgadmin
docker logs ecommerce_metabase
```

---

## 10. Resultado esperado

Tendrá su propia infraestructura y sus propios contenedores:

| Recurso | Ubicación |
|---|---|
| EC2 | AWS personal |
| Security Group | AWS personal |
| PostgreSQL | Contenedor Docker en EC2 |
| pgAdmin | Contenedor Docker en EC2, puerto 8080 |
| Metabase | Contenedor Docker en EC2, puerto 4000 |

### Acceso a los servicios

Una vez que los contenedores estén activos, se podrá acceder desde el navegador utilizando la IP pública de la instancia EC2:

| Servicio | URL |
|---|---|
| pgAdmin | `http://IP_PUBLICA:8080` |
| Metabase | `http://IP_PUBLICA:4000` |

Las credenciales de acceso se configuran mediante el archivo `.env`.

---

## 11. Eliminar la infraestructura

Cuando ya no se necesite utilizar el proyecto, es importante detener los contenedores y eliminar los recursos de AWS para evitar costos innecesarios.

### Paso 1. Detener los contenedores

Conectarse por SSH a la instancia EC2 y dirigirse al directorio del proyecto:

```bash
cd ~/workspaces/proyecto-final-bootcamp-devlights
```

Ejecutar:

```bash
docker compose --env-file .env -f docker/docker-compose.yml down
```

Este comando detiene y elimina los contenedores y la red de Docker, pero conserva los volúmenes con los datos.

Si también se desea eliminar los datos persistidos en los volúmenes de Docker, utilizar:

```bash
docker compose --env-file .env -f docker/docker-compose.yml down -v
```

**Advertencia:** la opción `-v` elimina los volúmenes y los datos almacenados en ellos.

### Paso 2. Destruir la infraestructura de AWS

Salir de la instancia EC2:

```bash
exit
```

Desde la computadora local, dirigirse a la raíz del repositorio y ejecutar:

```bash
./scripts/destroy.sh
```

Terraform solicitará confirmación antes de eliminar los recursos que administra.

Una vez finalizado el proceso, los recursos creados por Terraform serán eliminados.