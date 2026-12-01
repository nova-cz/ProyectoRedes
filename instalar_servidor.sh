#!/bin/bash
# ─────────────────────────────────────────────────────────────────────────────
#  NOVA MOTORS · Instalador del servidor de planta (AlmaLinux 9)
#  Proyecto ADR 2026
#
#  Uso:
#     sudo bash instalar_servidor.sh            # instala todo
#     sudo bash instalar_servidor.sh base       # solo paquetes base + Python
#     sudo bash instalar_servidor.sh nagios     # solo Nagios
#     sudo bash instalar_servidor.sh cacti      # solo Cacti
# ─────────────────────────────────────────────────────────────────────────────
set -u

if [ "$EUID" -ne 0 ]; then
    echo "Ejecuta este instalador con sudo:  sudo bash $0"
    exit 1
fi

paso()  { echo -e "\n\e[1;38;5;39m══▶ $*\e[0m"; }
bien()  { echo -e "  \e[1;32m✔\e[0m $*"; }
alerta(){ echo -e "  \e[1;33m!\e[0m $*"; }

abrir_http() {
    if systemctl is-active --quiet firewalld; then
        firewall-cmd --permanent --add-service=http >/dev/null && firewall-cmd --reload >/dev/null
        bien "Puerto HTTP (80) abierto en el firewall"
    fi
}

instalar_base() {
    paso "Habilitando repositorios EPEL y CRB"
    dnf install -y epel-release
    dnf config-manager --set-enabled crb 2>/dev/null || true

    paso "Instalando herramientas de administración, respaldo y monitoreo"
    dnf install -y python3 python3-pip cronie at rsync tar gzip bzip2 xfsdump psmisc \
                   nmap iftop htop wireshark wireshark-cli util-linux
    dnf install -y xhost 2>/dev/null || dnf install -y xorg-x11-server-utils 2>/dev/null || true
    dnf install -y dump 2>/dev/null \
        || alerta "El paquete 'dump' (para ext4) no está disponible; en XFS se usa xfsdump (ya instalado)."

    paso "Instalando librerías de Python para el menú (rich, questionary)"
    pip3 install --upgrade rich questionary

    paso "Activando servicios cron y at"
    systemctl enable --now crond atd

    if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
        usermod -aG wireshark "$SUDO_USER" && bien "$SUDO_USER agregado al grupo wireshark"
    fi
    bien "Base instalada"
}

instalar_nagios() {
    paso "Instalando Nagios Core + Apache + plugins"
    dnf install -y epel-release
    dnf install -y httpd php nagios nagios-common nagios-plugins-all

    echo
    read -r -s -p "  Contraseña para el usuario web 'nagiosadmin' [Enter = nova2026]: " NPASS
    echo
    NPASS=${NPASS:-nova2026}
    htpasswd -b -c /etc/nagios/passwd nagiosadmin "$NPASS" >/dev/null
    chown root:apache /etc/nagios/passwd
    chmod 640 /etc/nagios/passwd

    # El usuario 'nagios' debe poder leer su configuración
    chgrp -R nagios /etc/nagios && chmod -R g+rX /etc/nagios
    restorecon -R /etc/nagios 2>/dev/null || true

    # Apache debe leer el archivo de contraseñas y la configuración de Nagios
    chown root:apache /etc/nagios/passwd && chmod 640 /etc/nagios/passwd
    usermod -aG nagios apache
    systemctl enable --now php-fpm 2>/dev/null || true

    # Carpetas de trabajo de Nagios con el dueño correcto
    mkdir -p /var/run/nagios /var/log/nagios/archives /var/spool/nagios/checkresults /var/spool/nagios/cmd
    chown -R nagios:nagios /var/run/nagios /var/log/nagios /var/spool/nagios
    chmod -R u+rwX,g+rX /var/log/nagios /var/spool/nagios
    chown nagios:apache /var/spool/nagios/cmd && chmod 2775 /var/spool/nagios/cmd
    echo "d /run/nagios 0775 nagios nagios -" > /etc/tmpfiles.d/nagios-nova.conf

    # SELinux: permitir Apache y dejar solo a Nagios en modo permisivo
    if command -v getenforce >/dev/null && [ "$(getenforce)" = "Enforcing" ]; then
        dnf install -y policycoreutils-python-utils
        setsebool -P httpd_can_network_connect on 2>/dev/null || true
        restorecon -R /var/run/nagios /var/log/nagios /var/spool/nagios 2>/dev/null || true
        for d in nagios_t nagios_system_plugin_t nagios_services_plugin_t \
                 nagios_unconfined_plugin_t httpd_nagios_script_t; do
            semanage permissive -a "$d" 2>/dev/null || true
        done
    fi

    nagios -v /etc/nagios/nagios.cfg >/dev/null && bien "Configuración de Nagios válida"
    systemctl reset-failed nagios 2>/dev/null
    systemctl enable --now httpd nagios || journalctl -u nagios -n 20 --no-pager
    systemctl restart httpd
    abrir_http
    bien "Nagios listo en  http://localhost/nagios  (usuario: nagiosadmin)"
}

instalar_cacti() {
    paso "Instalando dependencias de Cacti (MariaDB, SNMP, PHP, rrdtool)"
    dnf install -y epel-release
    # Se instalan por separado: si un paquete no existe, los demás sí se instalan
    for p in httpd php php-fpm php-mysqlnd php-snmp php-gd php-ldap php-mbstring php-xml \
             php-intl php-gmp php-process mariadb-server net-snmp net-snmp-utils rrdtool \
             wget tar policycoreutils-python-utils; do
        dnf install -y "$p" >/dev/null 2>&1 && bien "$p" || alerta "$p no disponible (se omite)"
    done

    paso "Ajustando MariaDB para Cacti"
    cat > /etc/my.cnf.d/cacti.cnf <<'EOF2'
[mysqld]
character-set-server = utf8mb4
collation-server = utf8mb4_unicode_ci
max_heap_table_size = 128M
tmp_table_size = 128M
join_buffer_size = 64M
innodb_buffer_pool_size = 256M
innodb_doublewrite = OFF
innodb_flush_log_at_timeout = 3
innodb_read_io_threads = 32
innodb_write_io_threads = 16
innodb_io_capacity = 5000
innodb_io_capacity_max = 10000
EOF2
    systemctl enable --now mariadb snmpd
    systemctl restart mariadb

    # ── Cacti: paquete de EPEL si existe; si no (AlmaLinux 10), descarga oficial ──
    CACTI_DIR=""
    CONF=""
    if dnf install -y cacti >/dev/null 2>&1; then
        bien "Cacti instalado desde EPEL"
        CACTI_DIR=/usr/share/cacti
        for c in /etc/cacti/db.php /usr/share/cacti/include/config.php; do
            [ -f "$c" ] && grep -q database_username "$c" && CONF="$c" && break
        done
        SQLF=$(rpm -ql cacti | grep -E '/cacti\.sql$' | head -n 1)
    else
        paso "Cacti no está en los repositorios: descargando la versión oficial de cacti.net"
        CACTI_DIR=/var/www/html/cacti
        if [ ! -f "$CACTI_DIR/poller.php" ]; then
            cd /tmp && rm -rf cacti-*/ cacti-latest.tar.gz
            if wget -q -O cacti-latest.tar.gz https://files.cacti.net/cacti/linux/cacti-latest.tar.gz; then
                bien "Descargado de files.cacti.net"
            elif wget -q -O cacti-latest.tar.gz \
                    https://github.com/Cacti/cacti/archive/refs/tags/release/1.2.28.tar.gz; then
                bien "Descargado de github.com/Cacti (versión 1.2.28)"
            else
                alerta "No se pudo descargar Cacti (¿hay internet en la VM?)"; return 1
            fi
            tar -xzf cacti-latest.tar.gz
            mkdir -p "$CACTI_DIR"
            cp -a /tmp/cacti-*/. "$CACTI_DIR"/
            cd - >/dev/null
        fi
        CONF="$CACTI_DIR/include/config.php"
        [ -f "$CONF" ] || cp "$CACTI_DIR/include/config.php.dist" "$CONF"
        SQLF="$CACTI_DIR/cacti.sql"
        chown -R apache:apache "$CACTI_DIR"
        if command -v semanage >/dev/null; then
            semanage fcontext -a -t httpd_sys_rw_content_t "$CACTI_DIR(/.*)?" 2>/dev/null || true
            restorecon -R "$CACTI_DIR" 2>/dev/null || true
        fi
        # Recolector (poller) cada 5 minutos
        echo "*/5 * * * * apache /usr/bin/php $CACTI_DIR/poller.php > /dev/null 2>&1" > /etc/cron.d/cacti
        bien "Cacti descargado en $CACTI_DIR"
    fi

    paso "Creando base de datos 'cacti'"
    CPASS="cactiuser"
    mysql -u root <<SQL
CREATE DATABASE IF NOT EXISTS cacti CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'cactiuser'@'localhost' IDENTIFIED BY '${CPASS}';
ALTER USER 'cactiuser'@'localhost' IDENTIFIED BY '${CPASS}';
GRANT ALL PRIVILEGES ON cacti.* TO 'cactiuser'@'localhost';
GRANT SELECT ON mysql.time_zone_name TO 'cactiuser'@'localhost';
FLUSH PRIVILEGES;
SQL
    mysql_tzinfo_to_sql /usr/share/zoneinfo 2>/dev/null | mysql -u root mysql 2>/dev/null
    TABLAS=$(mysql -u root -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='cacti'")
    if [ "$TABLAS" = "0" ] && [ -f "$SQLF" ]; then
        mysql -u root cacti < "$SQLF" && bien "Esquema de Cacti importado"
    fi

    paso "Configurando conexión de Cacti a la base de datos"
    if [ -n "$CONF" ] && [ -f "$CONF" ]; then
        sed -i "s/^\$database_username.*/\$database_username = 'cactiuser';/" "$CONF"
        sed -i "s/^\$database_password.*/\$database_password = '${CPASS}';/" "$CONF"
        sed -i "s|^\$url_path.*|\$url_path = '/cacti/';|" "$CONF"
        bien "Credenciales escritas en $CONF"
    fi

    paso "Ajustando PHP (zona horaria, memoria)"
    sed -i 's|^;\?date.timezone.*|date.timezone = America/Mexico_City|' /etc/php.ini
    sed -i 's|^memory_limit.*|memory_limit = 512M|' /etc/php.ini
    sed -i 's|^max_execution_time.*|max_execution_time = 60|' /etc/php.ini
    [ -f /etc/cron.d/cacti ] && sed -i 's/^#\(.*poller\.php.*\)/\1/' /etc/cron.d/cacti

    if command -v setsebool >/dev/null; then
        setsebool -P httpd_can_network_connect on 2>/dev/null || true
        setsebool -P httpd_can_network_connect_db on 2>/dev/null || true
    fi

    systemctl enable --now php-fpm httpd snmpd mariadb
    systemctl restart php-fpm httpd
    abrir_http
    bien "Cacti listo en  http://localhost/cacti  (primer acceso: admin / admin, luego sigue el asistente)"
    echo "  Base de datos: cacti · usuario: cactiuser · contraseña: ${CPASS}"
}

case "${1:-todo}" in
    base)   instalar_base ;;
    nagios) instalar_nagios ;;
    cacti)  instalar_cacti ;;
    todo)   instalar_base; instalar_nagios; instalar_cacti ;;
    *)      echo "Opciones: base | nagios | cacti | todo"; exit 1 ;;
esac

echo -e "\n\e[1;32m════ Instalación terminada ════\e[0m"
echo "Ejecuta el menú con:   sudo python3 nova_admin.py"
