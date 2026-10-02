#!/bin/bash
set -euo pipefail

# Configurar entorno para evitar errores de HOME
export HOME=/root

# Variables from Terraform (ya interpoladas)
DOMAIN="${domain}"
REPO_URL="${repo_url}"
GIT_BRANCH="${git_branch}"
GIT_REPO="${git_repo}"
PROJECT_DIR="/srv/${git_repo}"
ENV_FILE="$${PROJECT_DIR}/.env"
SERVICE_USER="gm-api"
DB_NAME="${db_name}"
DB_USER="${db_user}"
DB_PASSWORD='${db_password}'  # comillas simples: el password lleva $ y !
DB_HOST="${db_host}"
DB_PORT="${db_port}"
S3_BUCKET="${bucket_name}"
AWS_REGION="${aws_region}"

# Log file for debugging (no se imprimen secretos)
LOG_FILE="/var/log/gm-deploy.log"
exec > >(tee -a $${LOG_FILE}) 2>&1

echo "========================================"
echo "Iniciando despliegue de GM Social API (Django/Gunicorn/Nginx)"
echo "Fecha: $(date)"
echo "========================================"

# 1. Actualizar sistema
echo "[1/11] Actualizando sistema..."
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
apt-get update
apt-get upgrade -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"

# 2. Dependencias: Nginx, Python/venv, compilacion, libpq (psycopg2), git
echo "[2/11] Instalando Nginx, Python, libpq y herramientas de compilacion..."
apt-get install -y nginx git python3 python3-venv python3-dev python3-pip \
  build-essential libpq-dev postgresql-client curl
python3 --version

# 3. Usuario de servicio
echo "[3/11] Creando usuario de servicio $${SERVICE_USER}..."
id "$${SERVICE_USER}" &>/dev/null || useradd --system --create-home --shell /usr/sbin/nologin "$${SERVICE_USER}"

# 4. Clonar proyecto
echo "[4/11] Clonando repositorio ($${GIT_BRANCH})..."
mkdir -p /srv
cd /srv
rm -rf "$${PROJECT_DIR}"
git clone --branch "$${GIT_BRANCH}" "$${REPO_URL}" "$${PROJECT_DIR}"
# Quitar el token del remote para no dejarlo guardado en .git/config
git -C "$${PROJECT_DIR}" remote set-url origin "$(echo "$${REPO_URL}" | sed -E 's|//[^@]+@|//|')"
git -C "$${PROJECT_DIR}" log -1 --format='Release: %H %s'

# 5. Entorno virtual y dependencias de produccion (sin Celery/Redis)
echo "[5/11] Creando venv e instalando requirements/prod.txt..."
python3 -m venv "$${PROJECT_DIR}/venv"
"$${PROJECT_DIR}/venv/bin/python" -m pip install --upgrade pip
"$${PROJECT_DIR}/venv/bin/python" -m pip install -r "$${PROJECT_DIR}/requirements/prod.txt"

# 6. Archivo .env en la raiz del proyecto (plantilla .env.prod de gm_social_deploy + valores del despliegue)
echo "[6/11] Generando $${ENV_FILE}..."
# La plantilla se embebe desde Terraform (file(".env.prod")); si falta, terraform falla antes de crear la instancia
cat > "$${ENV_FILE}" <<'ENVTPL_EOF'
${env_template}
ENVTPL_EOF
if [ ! -s "$${ENV_FILE}" ] || ! grep -q '^[A-Z_]*=' "$${ENV_FILE}"; then
  echo "ERROR: la plantilla .env.prod esta vacia o es invalida" >&2
  exit 1
fi

SECRET_KEY="$("$${PROJECT_DIR}/venv/bin/python" -c 'import secrets; print(secrets.token_urlsafe(64))')"

# set_env CLAVE VALOR: reemplaza la clave (o la agrega) con comillas simples, sin expansion.
# Formato valido para systemd EnvironmentFile y para 'source'. Usa ENVIRON para no interpretar $ ni \
set_env() {
  KEY_NAME="$1" KEY_VALUE="$2" awk '
    BEGIN { k = ENVIRON["KEY_NAME"]; v = ENVIRON["KEY_VALUE"]; found = 0 }
    index($0, k "=") == 1 { if (!found) print k "='"'"'" v "'"'"'"; found = 1; next }
    { print }
    END { if (!found) print k "='"'"'" v "'"'"'" }
  ' "$${ENV_FILE}" > "$${ENV_FILE}.tmp"
  mv "$${ENV_FILE}.tmp" "$${ENV_FILE}"
}

umask 077
set_env DJANGO_SETTINGS_MODULE "config.settings.prod"
set_env PROJECT_NAME "gm-social-api"
set_env SECRET_KEY "$${SECRET_KEY}"
set_env ALLOWED_HOSTS "$${DOMAIN},www.$${DOMAIN}"
set_env CORS_ALLOWED_ORIGINS "https://$${DOMAIN}"
set_env CSRF_TRUSTED_ORIGINS "https://$${DOMAIN}"
set_env DB_NAME "$${DB_NAME}"
set_env DB_USER "$${DB_USER}"
set_env DB_PASSWORD "$${DB_PASSWORD}"
set_env DB_HOST "$${DB_HOST}"
set_env DB_PORT "$${DB_PORT}"
set_env AWS_STORAGE_BUCKET_NAME "$${S3_BUCKET}"
set_env AWS_S3_REGION_NAME "$${AWS_REGION}"
set_env AWS_QUERYSTRING_EXPIRE "3600"
set_env TRUST_PROXY_SSL_HEADER "True"
set_env SECURE_HSTS_SECONDS "3600"
set_env SECURE_HSTS_INCLUDE_SUBDOMAINS "False"
set_env FIELDWORK_AGE_QUESTION_CODES "technical_age"
# Flag solo de desarrollo (settings.dev); no aplica en produccion
sed -i '/^CORS_ALLOW_ALL_ORIGINS=/d' "$${ENV_FILE}"
umask 022

# Permisos: codigo para gm-api (staticfiles escribible en collectstatic); .env solo root/gm-api
chown -R "$${SERVICE_USER}":"$${SERVICE_USER}" "$${PROJECT_DIR}"
chown root:"$${SERVICE_USER}" "$${ENV_FILE}"
chmod 640 "$${ENV_FILE}"

# Helper: ejecutar manage.py como gm-api con las variables productivas cargadas
run_manage() {
  sudo -u "$${SERVICE_USER}" bash -c "set -a; . $${ENV_FILE}; set +a; cd $${PROJECT_DIR} && venv/bin/python manage.py $* --settings=config.settings.prod"
}

# 7. Esperar a PostgreSQL (RDS) y preparar la aplicacion
echo "[7/11] Esperando a la base de datos $${DB_HOST}:$${DB_PORT}..."
for i in $(seq 1 60); do
  if PGPASSWORD="$${DB_PASSWORD}" pg_isready -h "$${DB_HOST}" -p "$${DB_PORT}" -q; then
    echo "Base de datos disponible"
    break
  fi
  echo "  intento $i/60..."
  sleep 10
done

echo "[8/11] check --deploy, migrate y collectstatic..."
# check --deploy se informa pero no detiene el despliegue; revisar los hallazgos en el log
run_manage check --deploy || echo "AVISO: check --deploy reporto hallazgos (revisar)"
run_manage migrate --plan
run_manage migrate --noinput
run_manage collectstatic --noinput
# La cuenta administrativa inicial se crea manualmente (procedimiento autorizado); no se cargan fixtures demo.

# 9. Servicio systemd (Gunicorn en loopback; sin gunicorn.socket)
echo "[9/11] Configurando servicio systemd gm-social-api..."
cat > /etc/systemd/system/gm-social-api.service <<UNITEOF
[Unit]
Description=GM Social API - Gunicorn
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$${SERVICE_USER}
Group=$${SERVICE_USER}
WorkingDirectory=$${PROJECT_DIR}
EnvironmentFile=$${ENV_FILE}
ExecStart=$${PROJECT_DIR}/venv/bin/gunicorn --bind 127.0.0.1:8000 --workers 2 --timeout 60 --access-logfile - --error-logfile - config.wsgi:application
Restart=on-failure
RestartSec=5
TimeoutStopSec=60
KillSignal=SIGTERM

[Install]
WantedBy=multi-user.target
UNITEOF
systemctl daemon-reload
systemctl enable --now gm-social-api

# 10. Nginx (el ALB termina TLS; Nginx solo escucha en 80)
echo "[10/11] Configurando Nginx..."
# El ALB envia X-Forwarded-Proto; se reenvia tal cual (no $scheme, que seria siempre http)
cat > /etc/nginx/conf.d/gm-forwarded-proto.conf <<'NGXEOF'
map $http_x_forwarded_proto $gm_forwarded_proto {
    default $http_x_forwarded_proto;
    ""      $scheme;
}
NGXEOF

cat > /etc/nginx/sites-available/gm-social-api <<'NGXEOF'
# Servidor por defecto: rechaza hosts desconocidos; responde el health check del ALB (/healthcheck)
server {
    listen 80 default_server;
    server_name _;

    location = /healthcheck {
        access_log off;
        default_type text/plain;
        return 200 "ok";
    }

    location / { return 444; }
}

server {
    listen 80;
    server_name __DOMAIN__ www.__DOMAIN__;

    # Ajustar segun pruebas de lotes PUSH (firmas base64) y exportaciones
    client_max_body_size 20m;

    # No publicar firmas mediante un alias local: viven en S3 privado
    location /media/ { return 404; }

    location = /healthcheck {
        access_log off;
        default_type text/plain;
        return 200 "ok";
    }

    location / {
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $gm_forwarded_proto;
        proxy_read_timeout 60s;
        proxy_pass http://127.0.0.1:8000;
    }
}
NGXEOF
sed -i "s|__DOMAIN__|$${DOMAIN}|g" /etc/nginx/sites-available/gm-social-api
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/gm-social-api /etc/nginx/sites-enabled/gm-social-api
nginx -t
systemctl enable nginx
systemctl reload nginx || systemctl restart nginx

# 11. Verificacion
echo "[11/11] Verificando servicios..."
sleep 5
systemctl is-active gm-social-api nginx
curl -fsS http://127.0.0.1/healthcheck && echo
curl -fsS -H "Host: $${DOMAIN}" -H "X-Forwarded-Proto: https" http://127.0.0.1/health/ping/ && echo \
  || echo "AVISO: /health/ping/ no respondio 200 (revisar: journalctl -u gm-social-api)"

echo "========================================"
echo "Despliegue completado"
echo "Aplicacion esperada en: https://$${DOMAIN}"
echo "Log: $${LOG_FILE}  |  Servicio: journalctl -u gm-social-api"
echo "========================================"
