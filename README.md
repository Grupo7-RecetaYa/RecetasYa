# RecetasYa

Plataforma de recetas electrónicas: los médicos emiten recetas y las farmacias gestionan la reserva y la entrega de medicamentos. La reserva de stock es **asíncrona** (cola SQS), de modo que emitir una receta no depende de la disponibilidad del inventario.

Este repositorio contiene la **orquestación** del sistema (Docker Compose, stack de Docker Swarm y scripts del clúster). El código de cada componente vive en su propio repositorio.

## Integrantes

### Grupo 7, JVY0101.
* JAVIER ALEJANDRO CASTILLO ONATT
* JOSE JESUS IBANEZ MUNOZ
* BENJAMIN SEBASTIAN SEGOVIA VALENZUELA

---
## Repositorios

| Componente | Puerto | Responsabilidad | Repositorio |
|---|---|---|---|
| api-gateway | 8080 | Punto único de entrada, enrutamiento y CORS | [api-gateway](https://github.com/Grupo7-RecetaYa/api-gateway) |
| auth-service | 8081 | Usuarios, roles y JWT | [auth-service](https://github.com/Grupo7-RecetaYa/auth-service) |
| receta-service | 8082 | Emisión y consulta de recetas | [receta-service](https://github.com/Grupo7-RecetaYa/receta-service) |
| inventory-service | 8083 | Stock y reservas (consume SQS) | [inventory-service](https://github.com/Grupo7-RecetaYa/inventory-service) |
| dispensing-service | 8084 | Dispensación de medicamentos | [dispensing-service](https://github.com/Grupo7-RecetaYa/dispensing-service) |
| notification-service | 8085 | Avisos por correo al médico | [notification-service](https://github.com/Grupo7-RecetaYa/notification-service) |
| alerta-stock-lambda | – | Función serverless (AWS Lambda) | [alerta-stock-lambda](https://github.com/Grupo7-RecetaYa/alerta-stock-lambda) |

Cada microservicio con persistencia tiene su propia base PostgreSQL (*Database per Service*).

## Arquitectura y flujo

```
Cliente -> api-gateway -> receta-service --(mensaje)--> SQS reserva-stock-queue
                                                              |
                                                              v
                                                      inventory-service
                                          reserva stock y actualiza la receta (RESERVADA / SIN_STOCK)
                                             |                                   |
                                             v                                   v
                              SQS notificacion-queue                  (solo si SIN_STOCK)
                                             |                        SQS alerta-stock-queue
                                             v                                   |
                                   notification-service                          v
                                  (correo al médico)               Lambda procesar-alerta-stock
                                                                                 |
                                                                                 v
                                                                    DynamoDB alertas-stock
```

1. El médico emite una receta; queda pendiente de reserva y se publica un mensaje en `reserva-stock-queue`.
2. `inventory-service` consume el mensaje, reserva el stock y actualiza el estado de la receta.
3. Publica el resultado en `notificacion-queue`, y `notification-service` avisa al médico.
4. Si la receta quedó `SIN_STOCK`, publica además una alerta en `alerta-stock-queue`. Una función Lambda la registra en DynamoDB para que la farmacia reponga el medicamento.

## Estructura de este repositorio

| Archivo | Contenido |
|---|---|
| `docker-compose.yml` | Ejecución local (LocalStack como SQS emulado) |
| `docker-compose.swarm.yml` | Stack para Docker Swarm (imágenes de GHCR, réplicas, red overlay) |
| `scripts/init-swarm.sh` | Inicializa el Swarm en el nodo manager |
| `scripts/join-node.sh` | Une un nodo worker o manager al clúster |
| `scripts/deploy-stack.sh` | Despliega o actualiza el stack completo |
| `scripts/provision-aws.sh` | Crea las colas SQS y la tabla DynamoDB si no existen |
| `.env.example` | Variables de entorno requeridas (el `.env` real nunca se sube) |

## Ejecución local (Docker Compose)

Requisitos: Docker y Docker Compose.

```bash
git clone https://github.com/Grupo7-RecetaYa/RecetasYa.git
cd RecetasYa
cp .env.example .env        # completar los valores
docker compose up -d --build
docker compose ps
```

El compose local usa LocalStack como SQS emulado. Comprobación: `http://localhost:8080/actuator/health`.

## CI/CD

Cada microservicio tiene un workflow de GitHub Actions (`.github/workflows/ci-cd.yml`) que se ejecuta en cada push a `main` y tiene tres etapas encadenadas:

1. **build-test:** compila y ejecuta los tests con un PostgreSQL (y una cola SQS de prueba, donde corresponde) levantados como servicios del pipeline.
2. **docker:** construye la imagen (Dockerfile multi-etapa: Maven para compilar e imagen JRE Alpine para ejecutar, con usuario sin privilegios) y la publica en GitHub Container Registry como `ghcr.io/grupo7-recetaya/<servicio>` (etiquetas `latest` y hash del commit).
3. **deploy:** entra por SSH al nodo manager del Swarm y ejecuta tres pasos:
   - **Provisión de servicios cloud:** `scripts/provision-aws.sh` crea las tres colas SQS y la tabla DynamoDB si no existen (es idempotente) usando el rol IAM de la instancia, sin claves.
   - **Despliegue:** `docker service update --update-order start-first` con la imagen recién publicada (etiquetada con el hash del commit), sin corte del servicio.
   - **Verificación:** consulta `http://<manager>:8080/actuator/health` hasta obtener `UP`; si no responde, el pipeline falla.

Si una etapa falla, las siguientes no se ejecutan: una imagen que no pasó los tests nunca se publica ni se despliega.

### Secrets de la organización

El acceso al manager se configura como *secrets* de la organización de GitHub (cifrados y compartidos por los seis repositorios de servicios). Sus valores no están en el código:

| Secret | Contenido |
|---|---|
| `SWARM_HOST` | IP pública del nodo manager (se actualiza si el laboratorio la cambia) |
| `SWARM_SSH_KEY` | Clave privada SSH de las instancias |

## Clúster Docker Swarm

Corre en AWS (Learner Lab) con 3 instancias EC2 Ubuntu con Docker: 1 manager y 2 workers. Grupo de seguridad: SSH (22) y 8080 abiertos; 2377/TCP, 7946/TCP+UDP y 4789/UDP solo entre los nodos del grupo.

### Inicializar el manager

```bash
sudo bash scripts/init-swarm.sh            # detecta la IP privada de la instancia
```

El script imprime los comandos para unir workers y managers.

### Añadir un worker o un manager

En el manager se obtiene el token (el rol depende de cuál se use):

```bash
sudo docker swarm join-token worker
sudo docker swarm join-token manager
```

En la máquina que se suma:

```bash
sudo bash scripts/join-node.sh <TOKEN> <IP_PRIVADA_MANAGER>
```

Verificar en el manager: `sudo docker node ls` (todos los nodos en `Ready`).

### Desplegar el stack

En el manager, con un archivo `.env` completo (ver `.env.example`):

```bash
git clone https://github.com/Grupo7-RecetaYa/RecetasYa.git && cd RecetasYa
cp .env.example .env && nano .env
sudo bash scripts/provision-aws.sh         # colas SQS y tabla DynamoDB (la primera vez)
sudo bash scripts/deploy-stack.sh          # opcional: pasar una etiqueta de imagen
sudo docker service ls
```

El stack usa las imágenes de GHCR, red overlay, healthchecks y `restart_policy` (Swarm reinicia los servicios que arrancan antes que su base de datos). Solo el gateway se publica (puerto 8080, en todos los nodos). Las bases de datos quedan fijadas al nodo manager por sus volúmenes locales.

### Escalar y actualizar

```bash
sudo docker service scale recetaya_receta-service=4
sudo docker service ps recetaya_receta-service --filter desired-state=running
sudo bash scripts/deploy-stack.sh          # actualiza con las imágenes nuevas, sin corte (start-first)
```

## Servicios cloud (AWS)

Región us-east-1. Las colas y la tabla las crea `scripts/provision-aws.sh` (desde el pipeline o a mano). La función Lambda y su trigger se crearon desde la consola con el rol `LabRole`, siguiendo los pasos del README de [alerta-stock-lambda](https://github.com/Grupo7-RecetaYa/alerta-stock-lambda). Los contenedores acceden a SQS con el rol de la instancia (`LabInstanceProfile`), sin claves en el código.

| Recurso | Uso |
|---|---|
| SQS `reserva-stock-queue` | receta-service (productor) -> inventory-service (consumidor) |
| SQS `notificacion-queue` | inventory-service (productor) -> notification-service (consumidor) |
| SQS `alerta-stock-queue` | inventory-service (productor) -> Lambda (consumidor) |
| Lambda `procesar-alerta-stock` | Registra las alertas de stock en DynamoDB |
| DynamoDB `alertas-stock` | Almacena las alertas (clave `alertaId`) |

El valor `AWS_SQS_ENDPOINT=aws` en el stack indica usar SQS real; con una URL (por ejemplo LocalStack) se usa un endpoint emulado.

## Estado del proyecto

| Componente | Estado |
|---|---|
| Microservicios con Dockerfile, un repositorio por servicio | Listo |
| Docker Compose local | Listo |
| Pipelines de build, test y publicación de imagen en GHCR (6 servicios) | Listo |
| Despliegue automático al clúster desde el pipeline, con verificación de salud | Listo |
| Provisión de colas SQS y tabla DynamoDB desde el pipeline (script de AWS CLI) | Listo |
| Clúster Swarm (1 manager + 2 workers), stack, scripts y escalado | Listo |
| SQS real con productores y consumidores | Listo |
| Función Lambda disparada por SQS y escritura en DynamoDB | Listo |
<<<<<<< HEAD
| Provisión con una herramienta de infraestructura como código (Terraform o CloudFormation) | Pendiente (hoy se usa un script de AWS CLI; la Lambda se creó desde la consola) |
=======
| Despliegue automático al clúster desde el pipeline | Listo |
| Provisión de servicios cloud desde el pipeline | Listo |
>>>>>>> 133c26512405937347add0ade5a3b92c6a4d6d27
| API Gateway gestionado en AWS | Pendiente (el punto de entrada es el servicio `api-gateway`, de Spring) |
