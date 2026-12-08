# RecetasYa

Plataforma de recetas electrónicas: los médicos emiten recetas y las farmacias gestionan la reserva y la entrega de medicamentos. La reserva de stock es **asíncrona** (cola SQS), de modo que emitir una receta no depende de la disponibilidad del inventario.

Este repositorio contiene la **orquestación** del sistema (Docker Compose, stack de Docker Swarm y scripts del clúster). El código de cada componente vive en su propio repositorio.

## Integrantes

### Grupo 7, JVY0101.
* JAVIER ALEJANDRO CASTILLO ONATT
*  JOSE JESUS IBANEZ MUNOZ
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

Cada microservicio tiene un workflow de GitHub Actions (`.github/workflows/ci-cd.yml`) con dos etapas:

1. **build-test:** compila y ejecuta los tests con un PostgreSQL (y una cola SQS de prueba, donde corresponde) levantados como servicios del pipeline.
2. **docker:** construye la imagen y la publica en GitHub Container Registry como `ghcr.io/grupo7-recetaya/<servicio>` (etiquetas `latest` y hash del commit). Solo corre en pushes a `main` y solo si los tests pasaron.

## Clúster Docker Swarm

Corre en AWS (Learner Lab) con 3 instancias EC2 Ubuntu con Docker: 1 manager y 2 workers. Grupo de seguridad: SSH (22) y 8080 abiertos; 2377/TCP, 7946/TCP+UDP y 4789/UDP solo entre los nodos del grupo.

Archivos: [`docker-compose.swarm.yml`](docker-compose.swarm.yml) y la carpeta [`scripts/`](scripts).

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
sudo bash scripts/deploy-stack.sh          # opcional: pasar una etiqueta de imagen
sudo docker service ls
```

El stack usa las imágenes de GHCR, red overlay, healthchecks y `restart_policy` (Swarm reinicia los servicios que arrancan antes que su base de datos). Solo el gateway se publica (puerto 8080, en todos los nodos). Las bases de datos y SQS quedan fijadas al nodo manager por sus volúmenes locales.

### Escalar y actualizar

```bash
sudo docker service scale recetaya_receta-service=4
sudo docker service ps recetaya_receta-service --filter desired-state=running
sudo bash scripts/deploy-stack.sh          # actualiza con las imágenes nuevas, sin corte (start-first)
```

## Servicios cloud (AWS)

Las colas, la función y la tabla se crearon en la consola de AWS (región us-east-1) con el rol `LabRole`; los contenedores acceden a SQS con el rol de la instancia (`LabInstanceProfile`), sin claves en el código.

| Recurso | Uso |
|---|---|
| SQS `reserva-stock-queue` | receta-service (productor) -> inventory-service (consumidor) |
| SQS `notificacion-queue` | inventory-service (productor) -> notification-service (consumidor) |
| SQS `alerta-stock-queue` | inventory-service (productor) -> Lambda (consumidor) |
| Lambda `procesar-alerta-stock` | Registra las alertas de stock; ver [alerta-stock-lambda](https://github.com/Grupo7-RecetaYa/alerta-stock-lambda) |
| DynamoDB `alertas-stock` | Almacena las alertas (clave `alertaId`) |

El valor `AWS_SQS_ENDPOINT=aws` en el stack indica usar SQS real; con una URL (por ejemplo LocalStack) se usa un endpoint emulado.

## Estado del proyecto

| Componente | Estado |
|---|---|
| Microservicios con Dockerfile, un repositorio por servicio | Listo |
| Docker Compose local | Listo |
| Pipelines de build, test y publicación de imagen en GHCR (6 servicios) | Listo |
| Clúster Swarm (1 manager + 2 workers), stack, scripts y escalado | Listo |
| SQS real con productores y consumidores | Listo |
| Función Lambda disparada por SQS y escritura en DynamoDB | Listo |
| Despliegue automático al clúster desde el pipeline | Pendiente (hoy el despliegue se ejecuta con `scripts/deploy-stack.sh`) |
| Provisión de servicios cloud desde el pipeline | Pendiente (hoy se crean desde la consola; pasos en el README de la Lambda) |
| API Gateway gestionado en AWS | Pendiente (el punto de entrada es el servicio `api-gateway`, de Spring) |


