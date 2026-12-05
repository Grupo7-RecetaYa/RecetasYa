#!/usr/bin/env bash
# Despliega (o actualiza) el stack de RecetasYa en el Swarm.
#
# Uso (en el MANAGER, dentro de la carpeta del repositorio RecetasYa):
#   sudo bash scripts/deploy-stack.sh            # usa imágenes con la etiqueta latest
#   sudo bash scripts/deploy-stack.sh <tag>      # usa otra etiqueta (por ejemplo, un hash de commit)
#
# Requiere un archivo .env en la raíz del repositorio (ver .env.example).
# docker stack deploy no lee .env por sí solo, por eso se cargan las variables aquí.
set -euo pipefail

cd "$(dirname "$0")/.."

if [ ! -f .env ]; then
  echo "Falta el archivo .env. Copia .env.example a .env y completa los valores." >&2
  exit 1
fi

if [ "$(docker info --format '{{.Swarm.ControlAvailable}}')" != "true" ]; then
  echo "Este comando debe ejecutarse en un nodo MANAGER del Swarm." >&2
  exit 1
fi

set -a
. ./.env
set +a
export IMAGE_TAG="${1:-latest}"

echo "Desplegando stack 'recetaya' con imágenes etiquetadas '$IMAGE_TAG' ..."
docker stack deploy -c docker-compose.swarm.yml --prune recetaya

echo
docker stack services recetaya
echo
echo "Seguimiento: sudo docker service ls   |   sudo docker stack ps recetaya"
