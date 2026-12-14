#!/usr/bin/env bash
# Génère la paire de clés RSA utilisée pour signer les jetons (RS256).
#
# La clé privée ne doit JAMAIS quitter le serveur d'API ni être committée.
# La clé publique, elle, est destinée à être diffusée : c'est tout l'intérêt
# de RS256 — n'importe qui peut vérifier un jeton, seule l'API peut en émettre.
set -euo pipefail

KEY_DIR="${1:-./secrets}"
KEY_ID="${2:-anima-k1}"

mkdir -p "$KEY_DIR"

if [[ -f "$KEY_DIR/jwt_private.pem" ]]; then
  echo "⚠️  $KEY_DIR/jwt_private.pem existe déjà."
  echo "    Pour effectuer une rotation, générez la nouvelle clé sous un autre"
  echo "    identifiant et conservez l'ancienne clé publique sous la forme"
  echo "    jwt_public.<ancien-kid>.pem : les jetons déjà émis resteront"
  echo "    vérifiables jusqu'à leur expiration."
  exit 1
fi

# 4096 bits : les jetons d'accès ne vivent que 15 minutes, mais la clé de
# signature, elle, reste en service des années.
openssl genrsa -out "$KEY_DIR/jwt_private.pem" 4096
openssl rsa -in "$KEY_DIR/jwt_private.pem" -pubout -out "$KEY_DIR/jwt_public.pem"

chmod 600 "$KEY_DIR/jwt_private.pem"
chmod 644 "$KEY_DIR/jwt_public.pem"

echo "✅ Clés générées dans $KEY_DIR (kid : $KEY_ID)"
echo "   Renseignez JWT_KEY_ID=$KEY_ID dans votre .env"
