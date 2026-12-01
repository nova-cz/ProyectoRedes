# NOVA MOTORS · Consola de Administración (Proyecto ADR 2026)

**Shell script (Bash)** con menú en la terminal para administrar el servidor de una
**armadora automotriz** (empresa ficticia *Nova Motors*) sobre **AlmaLinux 9/10**.
Los menús usan `dialog` (ventanas con flechas ↑↓ y Enter).

![Banner](captura_banner.png)
![Menú principal](captura_menu.png)

## Archivos

| Archivo | Para qué sirve |
|---|---|
| `nova_admin.sh` | **El proyecto.** Todo el menú en un solo shell script. |
| `instalar_servidor.sh` | Instala los paquetes y deja funcionando Nagios y Cacti. |
| `version_python/` | Versión anterior en Python (solo como referencia). |

## Descargar en la VM

```bash
sudo dnf install -y git
git clone https://github.com/nova-cz/ProyectoRedes.git
cd ProyectoRedes
```

## Instalación (una sola vez)

```bash
sudo bash instalar_servidor.sh          # todo (base + Nagios + Cacti)
sudo bash instalar_servidor.sh base     # o solo una parte: base | nagios | cacti
```

## Ejecutar

```bash
sudo bash nova_admin.sh
```

Flechas ↑↓ y Enter para elegir · **Regresar** o **Esc** vuelve al menú anterior.

## Estructura del menú

```
1. Actividades de gestión
   ├─ Usuarios ─ Alta · Baja · Modificar · Consulta
   ├─ Grupos   ─ Alta · Baja · Modificar · Consulta   (cada departamento = un grupo)
   ├─ Procesos ─ Por usuario activo · Del sistema      (+ top, pstree, kill)
   └─ Inicializar estructura de la planta (crea departamentos y /srv/planta con datos)
2. Automatización de tareas
   ├─ Cron ─ Listar (y eliminar) · Programar · Instalar 2 tareas de ejemplo
   └─ At   ─ Listar (y cancelar) · Programar
3. Respaldo de la información
   ├─ tar + gzip   ─ crear / restaurar / ver contenido
   ├─ tar + bzip2  ─ crear / restaurar / ver contenido
   ├─ rsync        ─ local o remoto por SSH, modo espejo, simulación
   └─ dump/restore ─ detecta la USB, la monta y respalda / y /boot (sistema completo)
4. Seguridad y monitoreo
   ├─ Panel en vivo (CPU, RAM, disco, red, procesos)
   ├─ Nmap · iftop · Wireshark         (pueden guardar el resultado en archivo)
   ├─ Nagios (navegador) · Cacti (navegador)
   ├─ Estado de servicios
   ├─ Generar reporte de monitoreo (archivo .txt)
   └─ Ver archivos de monitoreo guardados
```

## Cómo está hecho

- **Interfaz:** `dialog` (menús, casillas, barras de progreso y ventanas de texto) + colores ANSI.
- **Comandos:** cada opción ejecuta directamente el comando de Linux (`useradd`, `groupadd`,
  `crontab`, `at`, `tar`, `rsync`, `xfsdump`, `nmap`, `iftop`, `tshark`, `systemctl`…).
- Todas las acciones quedan registradas en `/var/log/nova_admin.log`.
- Resultados de monitoreo en `/var/log/planta/monitoreo/`.

## Credenciales

| Herramienta | Usuario | Contraseña |
|---|---|---|
| Nagios (`localhost/nagios`) | `nagiosadmin` | `nova2026` |
| Cacti (`localhost/cacti`) | `admin` | `Nova2026!` (primer acceso `admin`/`admin`) |
| Base de datos de Cacti | `cactiuser` | `cactiuser` |

## Notas

- **dump/restore:** AlmaLinux usa XFS, así que se usa `xfsdump`/`xfsrestore`; en ext4 se usa `dump`/`restore`.
- **Wireshark** necesita escritorio gráfico; sin escritorio se usa `tshark`.
- Para cambiar el nombre de la empresa o los departamentos, edita las variables al inicio de `nova_admin.sh`.
