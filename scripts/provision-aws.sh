#!/usr/bin/env bash
# Provisiona los servicios cloud que usa RecetasYa en AWS: colas SQS y tabla DynamoDB.
#
# Es idempotente: si los recursos ya existen no los toca, así que puede ejecutarse
# en cada despliegue. Lo invoca el job "deploy" de los pipelines por SSH en el manager.
#
# No usa claves: toma las credenciales del rol IAM de la instancia (LabInstanceProfile).
#
# Uso (en el manager):  sudo bash scripts/provision-aws.sh
set -euo pipefail

export AWS_DEFAULT_REGION="${AWS_REGION:-us-east-1}"

if ! command -v aws >/dev/null 2>&1; then
  echo "Instalando AWS CLI..."
  snap install aws-cli --classic >/dev/null
fi

# --- Colas SQS ---
for cola in reserva-stock-queue notificacion-queue alerta-stock-queue; do
  aws sqs create-queue --queue-name "$cola" >/dev/null
  echo "Cola lista: $cola"
done

# --- Tabla DynamoDB para las alertas de stock ---
if aws dynamodb describe-table --table-name alertas-stock >/dev/null 2>&1; then
  echo "Tabla lista: alertas-stock"
else
  aws dynamodb create-table \
    --table-name alertas-stock \
    --attribute-definitions AttributeName=alertaId,AttributeType=S \
    --key-schema AttributeName=alertaId,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST >/dev/null
  aws dynamodb wait table-exists --table-name alertas-stock
  echo "Tabla creada: alertas-stock"
fi

echo "Servicios cloud listos."
