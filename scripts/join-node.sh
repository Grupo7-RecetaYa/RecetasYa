#!/usr/bin/env bash
# Une esta máquina a un clúster Docker Swarm existente.
#
# Uso (en la máquina que se quiere sumar):
#   sudo bash scripts/join-node.sh <TOKEN> <IP_PRIVADA_MANAGER>
#
# El token de worker o de manager se obtiene en el manager con:
#   sudo docker swarm join-token worker
#   sudo docker swarm join-token manager
# El rol del nodo lo define el token que se use.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "Uso: sudo bash scripts/join-node.sh <TOKEN> <IP_PRIVADA_MANAGER>" >&2
  exit 1
fi

TOKEN="$1"
MANAGER_IP="$2"

if [ "$(docker info --format '{{.Swarm.LocalNodeState}}')" = "active" ]; then
  echo "Este nodo ya forma parte de un Swarm. Para cambiarlo: sudo docker swarm leave"
  exit 0
fi

docker swarm join --token "$TOKEN" "$MANAGER_IP:2377"
echo "Listo. Verificar en el manager con: sudo docker node ls"
