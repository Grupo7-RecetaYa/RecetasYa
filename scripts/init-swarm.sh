#!/usr/bin/env bash
# Inicializa el clúster Docker Swarm en el nodo MANAGER.
#
# Uso (en la máquina que será manager):
#   sudo bash scripts/init-swarm.sh                  # detecta la IP privada de la instancia EC2
#   sudo bash scripts/init-swarm.sh 172.31.22.37     # o indicándola a mano
#
# Al terminar imprime los comandos para unir workers y managers adicionales.
set -euo pipefail

IP="${1:-}"

if [ -z "$IP" ]; then
  # IP privada de la instancia EC2 (servicio de metadatos IMDSv2)
  TOKEN=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
  IP=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
    http://169.254.169.254/latest/meta-data/local-ipv4)
fi

if [ -z "$IP" ]; then
  echo "No se pudo detectar la IP privada. Indícala como argumento." >&2
  exit 1
fi

if [ "$(docker info --format '{{.Swarm.LocalNodeState}}')" = "active" ]; then
  echo "Este nodo ya forma parte de un Swarm:"
  docker node ls
  exit 0
fi

echo "Inicializando Swarm con IP $IP ..."
docker swarm init --advertise-addr "$IP"

echo
echo "=== Para unir un WORKER, ejecutar en la otra máquina ==="
echo "sudo bash scripts/join-node.sh <TOKEN> $IP"
docker swarm join-token worker
echo
echo "=== Para unir otro MANAGER ==="
docker swarm join-token manager
