#!/usr/bin/env bash
# -----------------------------------------------------------------------------
#  NOVA MOTORS · Consola de Administracion del Servidor de Planta
#  Proyecto ADR 2026 — Administracion de Redes
#
#  Sector: Armadora automotriz (empresa ficticia "Nova Motors").
#  Sistema: AlmaLinux 9/10.   Interfaz: dialog (menus en la terminal).
#
#  Ejecutar como root:
#      sudo bash nova_admin.sh
# -----------------------------------------------------------------------------

# ═════════════════════════════════════════════════════════════════════════════
#  CONFIGURACION GENERAL
# ═════════════════════════════════════════════════════════════════════════════
EMPRESA="NOVA MOTORS"
LEMA="Planta de Ensamble Automotriz · Servidor de Planta"
DEPARTAMENTOS=(produccion ensamble pintura soldadura calidad logistica ingenieria mantenimiento)
DIR_PLANTA="/srv/planta"
DIR_RESPALDOS="/respaldos"
DIR_MONITOREO="/var/log/planta/monitoreo"
PUNTO_USB="/mnt/usb_respaldo"
LOG="/var/log/nova_admin.log"
SCRIPT_ESTADO="/usr/local/bin/planta-estado.sh"
SCRIPT_RESPALDO="/usr/local/bin/planta-respaldo.sh"

TMP=$(mktemp -d /tmp/nova_admin.XXXXXX)
trap 'rm -rf "$TMP"; tput cnorm 2>/dev/null' EXIT
trap ':' INT          # Ctrl+C detiene el comando en curso, no el menu

# Colores ANSI para lo que se imprime fuera de dialog
AZUL=$'\e[1;38;5;39m'; NARANJA=$'\e[1;38;5;208m'; VERDE=$'\e[1;32m'
ROJO=$'\e[1;31m'; AMARILLO=$'\e[1;33m'; GRIS=$'\e[38;5;245m'; NEGRITA=$'\e[1m'; RESET=$'\e[0m'

# ═════════════════════════════════════════════════════════════════════════════
#  UTILIDADES (ventanas de dialog y ejecucion de comandos)
# ═════════════════════════════════════════════════════════════════════════════

# Tema de colores de dialog: fondo oscuro, bordes azules y acentos amarillos
crear_tema() {
    cat > "$TMP/dialogrc" <<'EOF'
use_shadow = ON
use_colors = ON
screen_color = (CYAN,BLACK,ON)
shadow_color = (BLACK,BLACK,ON)
dialog_color = (WHITE,BLACK,OFF)
title_color = (YELLOW,BLACK,ON)
border_color = (CYAN,BLACK,ON)
border2_color = (CYAN,BLACK,ON)
button_active_color = (BLACK,YELLOW,ON)
button_inactive_color = (WHITE,BLACK,OFF)
button_key_active_color = (BLACK,YELLOW,ON)
button_key_inactive_color = (YELLOW,BLACK,ON)
button_label_active_color = (BLACK,YELLOW,ON)
button_label_inactive_color = (WHITE,BLACK,ON)
inputbox_color = (WHITE,BLACK,ON)
inputbox_border_color = (CYAN,BLACK,ON)
inputbox_border2_color = (CYAN,BLACK,ON)
searchbox_color = (WHITE,BLACK,OFF)
searchbox_title_color = (YELLOW,BLACK,ON)
searchbox_border_color = (CYAN,BLACK,ON)
searchbox_border2_color = (CYAN,BLACK,ON)
position_indicator_color = (YELLOW,BLACK,ON)
menubox_color = (WHITE,BLACK,OFF)
menubox_border_color = (CYAN,BLACK,ON)
menubox_border2_color = (CYAN,BLACK,ON)
item_color = (WHITE,BLACK,OFF)
item_selected_color = (BLACK,CYAN,ON)
tag_color = (YELLOW,BLACK,ON)
tag_selected_color = (BLACK,CYAN,ON)
tag_key_color = (YELLOW,BLACK,ON)
tag_key_selected_color = (BLACK,CYAN,ON)
check_color = (WHITE,BLACK,OFF)
check_selected_color = (BLACK,CYAN,ON)
uarrow_color = (YELLOW,BLACK,ON)
darrow_color = (YELLOW,BLACK,ON)
itemhelp_color = (CYAN,BLACK,OFF)
gauge_color = (CYAN,BLACK,ON)
EOF
    export DIALOGRC="$TMP/dialogrc"
}

tamano_pantalla() {
    ALTO=$(( $(tput lines) - 4 )); ANCHO=$(( $(tput cols) - 6 ))
    (( ALTO < 15 )) && ALTO=15; (( ANCHO < 70 )) && ANCHO=70
}

# Llama a dialog y regresa la respuesta por la salida estandar
D() {
    dialog --colors --backtitle "$BACKTITLE" --cancel-label "Regresar" \
           --yes-label "Si" --no-label "No" "$@" 3>&1 1>&2 2>&3
}

msg()      { D --title " $1 " --msgbox "$2" 0 0 >/dev/null; }
info_box() { dialog --colors --backtitle "$BACKTITLE" --title " $1 " --infobox "$2" 0 0; }
sino()     { D --title " $1 " --yesno "$2" 0 0 >/dev/null; }
entrada()  { D --title " $1 " --ok-label "Aceptar" --inputbox "$2" 10 76 "${3:-}"; }
clave()    { D --title " $1 " --ok-label "Aceptar" --insecure --passwordbox "$2" 10 76; }

# menu "Titulo" "Texto" tag1 desc1 tag2 desc2 ...
menu() {
    local t="$1" x="$2" n l; shift 2
    n=$(( $# / 2 )); (( n > 14 )) && n=14
    l=$(printf '%b' "$x" | wc -l)
    D --title " $t " --ok-label "Elegir" --menu "$x" $(( n + l + 8 )) 76 "$n" "$@"
}

# casillas "Titulo" "Texto" tag1 desc1 on/off ...   (una respuesta por linea)
casillas() {
    local t="$1" x="$2" n l; shift 2
    n=$(( $# / 3 )); (( n > 14 )) && n=14
    l=$(printf '%b' "$x" | wc -l)
    D --title " $t " --ok-label "Aceptar" --separate-output --checklist \
      "$x\n\Z4(Espacio marca · Enter acepta)\Zn" $(( n + l + 9 )) 76 "$n" "$@"
}

# Muestra un archivo de texto con barra de desplazamiento
ver_archivo() { tamano_pantalla; D --title " $1 " --exit-label "Regresar" --textbox "$2" "$ALTO" "$ANCHO" >/dev/null; }

# Ejecuta un comando y muestra su salida en vivo dentro de una ventana
en_vivo() {   # en_vivo "Titulo" comando args...
    local titulo="$1"; shift
    tamano_pantalla
    "$@" 2>&1 | dialog --colors --backtitle "$BACKTITLE" --title " $titulo " \
        --programbox "\Z3\$ $*\Zn" "$ALTO" "$ANCHO"
    return "${PIPESTATUS[0]}"
}

# Pide un dato y lo valida con una expresion regular
pedir_validado() {   # titulo texto default regex mensaje_error
    local v
    while true; do
        v=$(entrada "$1" "$2" "$3") || return 1
        [[ $v =~ $4 ]] && { echo "$v"; return 0; }
        msg "Dato invalido" "$5"
    done
}

NOMBRE_RE='^[a-z_][a-z0-9_-]{0,31}$'
MSG_NOMBRE="Usa minusculas, numeros, '-' o '_' (max. 32, sin espacios ni acentos)."

registrar() { echo "$(date '+%F %T') [${SUDO_USER:-root}] $*" >> "$LOG" 2>/dev/null; }
existe()    { command -v "$1" >/dev/null 2>&1; }
tam()       { numfmt --to=iec --suffix=B "${1:-0}" 2>/dev/null || echo "$1 B"; }

datos_sistema() {
    HOST=$(hostname)
    IP=$(hostname -I 2>/dev/null | awk '{print $1}'); IP=${IP:-sin red}
    DISTRO=$(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Linux}")
    ACTIVO=$(uptime -p 2>/dev/null | sed 's/^up //')
}

# ═════════════════════════════════════════════════════════════════════════════
#  BANNER
# ═════════════════════════════════════════════════════════════════════════════
banner() {
    clear
    datos_sistema
    echo
    echo "${AZUL}   ███╗   ██╗ ██████╗ ██╗   ██╗ █████╗     ███╗   ███╗ ██████╗ ████████╗ ██████╗ ██████╗ ███████╗${RESET}"
    echo "${AZUL}   ████╗  ██║██╔═══██╗██║   ██║██╔══██╗    ████╗ ████║██╔═══██╗╚══██╔══╝██╔═══██╗██╔══██╗██╔════╝${RESET}"
    echo "${AZUL}   ██╔██╗ ██║██║   ██║██║   ██║███████║    ██╔████╔██║██║   ██║   ██║   ██║   ██║██████╔╝███████╗${RESET}"
    echo "${AZUL}   ██║╚██╗██║██║   ██║╚██╗ ██╔╝██╔══██║    ██║╚██╔╝██║██║   ██║   ██║   ██║   ██║██╔══██╗╚════██║${RESET}"
    echo "${AZUL}   ██║ ╚████║╚██████╔╝ ╚████╔╝ ██║  ██║    ██║ ╚═╝ ██║╚██████╔╝   ██║   ╚██████╔╝██║  ██║███████║${RESET}"
    echo "${AZUL}   ╚═╝  ╚═══╝ ╚═════╝   ╚═══╝  ╚═╝  ╚═╝    ╚═╝     ╚═╝ ╚═════╝    ╚═╝    ╚═════╝ ╚═╝  ╚═╝╚══════╝${RESET}"
    echo
    echo "${NARANJA}                      ______________                    ${LEMA}${RESET}"
    echo "${NARANJA}                 ____//__][__][___|_\\____               ${GRIS}Proyecto ADR 2026 · Administracion de Redes${RESET}"
    echo "${NARANJA}                |  _     NOVA     _      |${RESET}"
    echo "${NARANJA}                '-(_)-------------(_)----'${RESET}"
    echo
    echo "   ${GRIS}Equipo:${RESET} ${NEGRITA}$HOST${RESET}   ${GRIS}IP:${RESET} ${NEGRITA}$IP${RESET}   ${GRIS}Sistema:${RESET} ${NEGRITA}$DISTRO${RESET}   ${GRIS}Encendido:${RESET} ${NEGRITA}$ACTIVO${RESET}"
    echo
}

verificar_dependencias() {
    local faltan=() p
    for p in dialog useradd crontab at tar gzip bzip2 rsync xfsdump nmap iftop wireshark tshark; do
        existe "$p" || faltan+=("$p")
    done
    if (( ${#faltan[@]} )); then
        echo "   ${AMARILLO}⚠ Faltan programas:${RESET} ${faltan[*]}"
        echo "   ${GRIS}Ejecuta: sudo bash instalar_servidor.sh${RESET}"
        echo
    fi
}

# ═════════════════════════════════════════════════════════════════════════════
#  1. GESTION · USUARIOS
# ═════════════════════════════════════════════════════════════════════════════
lista_usuarios() { getent passwd | awk -F: '$3>=1000 && $3!=65534'; }

elegir_usuario() {   # $1 = texto de la pregunta
    local items=() u uid gecos
    while IFS=: read -r u _ uid _ gecos _; do
        gecos=${gecos%%,*}; items+=("$u" "${gecos:--}")
    done < <(lista_usuarios)
    (( ${#items[@]} )) || { msg "Usuarios" "No hay usuarios creados todavia."; return 1; }
    menu "Usuarios" "$1" "${items[@]}"
}

lista_grupos() {   # departamentos primero, luego el resto de grupos (GID >= 1000)
    local g todos
    todos=$(getent group | awk -F: '$3>=1000 && $3!=65534 {print $1}')
    for g in "${DEPARTAMENTOS[@]}"; do grep -qx "$g" <<<"$todos" && echo "$g"; done
    grep -vxF -f <(printf '%s\n' "${DEPARTAMENTOS[@]}") <<<"$todos"
}

usuario_alta() {
    local login nombre puesto depto shell p1 p2 items=(ninguno "Sin departamento") g salida
    login=$(pedir_validado "Alta de usuario" "Nombre de usuario (login):" "" "$NOMBRE_RE" "$MSG_NOMBRE") || return
    id "$login" &>/dev/null && { msg "Error" "El usuario '$login' ya existe."; return; }
    nombre=$(entrada "Alta de usuario" "Nombre completo:") || return
    puesto=$(entrada "Alta de usuario" "Puesto (ej. Operador de linea, Supervisor):") || return
    while read -r g; do [[ -n $g ]] && items+=("$g" "Departamento / grupo"); done < <(lista_grupos)
    depto=$(menu "Alta de usuario" "Departamento (grupo):" "${items[@]}") || return
    shell=$(menu "Alta de usuario" "Shell de inicio:" \
        /bin/bash "Acceso normal a la terminal" /sbin/nologin "Sin acceso a la terminal") || return
    p1=$(clave "Alta de usuario" "Contraseña:") || return
    p2=$(clave "Alta de usuario" "Repite la contraseña:") || return
    [[ -z $p1 || $p1 != "$p2" ]] && { msg "Error" "Las contraseñas no coinciden o estan vacias."; return; }

    sino "Confirmar alta" "\Z3Login:\Zn $login\n\Z3Nombre:\Zn $nombre\n\Z3Puesto:\Zn $puesto\n\Z3Departamento:\Zn $depto\n\Z3Shell:\Zn $shell\n\n¿Crear el usuario?" || return

    local args=(-m -c "$nombre,$puesto" -s "$shell")
    [[ $depto != ninguno ]] && args+=(-G "$depto")
    if salida=$(useradd "${args[@]}" "$login" 2>&1); then
        echo "$login:$p1" | chpasswd
        registrar "ALTA usuario $login ($depto)"
        msg "Listo" "\Z2✔ Usuario $login creado\Zn con su carpeta /home/$login.\n\nComando: useradd ${args[*]} $login"
    else
        msg "Error" "No se pudo crear:\n$salida"
    fi
}

usuario_baja() {
    local u borrar=() salida
    u=$(elegir_usuario "¿Que usuario daras de baja?") || return
    sino "Baja de usuario" "¿Borrar tambien su carpeta personal (/home/$u)?" && borrar=(-r)
    sino "Baja de usuario" "\Z1Se eliminara la cuenta '$u'.\Zn\n\n¿Seguro que deseas continuar?" || return
    pkill -KILL -u "$u" 2>/dev/null
    if salida=$(userdel "${borrar[@]}" "$u" 2>&1) || [[ $? -eq 12 ]]; then
        registrar "BAJA usuario $u ${borrar[*]}"
        msg "Listo" "\Z2✔ Usuario $u eliminado.\Zn\n\nComando: userdel ${borrar[*]} $u"
    else
        msg "Error" "No se pudo eliminar:\n$salida"
    fi
}

usuario_modificar() {
    local u accion salida="" c=0 a b g sel items
    u=$(elegir_usuario "¿Que usuario quieres modificar?") || return
    accion=$(menu "Modificar $u" "¿Que deseas modificar?" \
        gecos "Nombre completo / puesto" \
        pass  "Contraseña" \
        addg  "Agregar a departamentos (grupos)" \
        delg  "Quitar de un departamento" \
        shell "Shell de inicio" \
        lock  "Bloquear / desbloquear cuenta" \
        login "Cambiar nombre de login") || return
    case $accion in
        gecos)
            a=$(entrada "Modificar $u" "Nuevo nombre completo:") || return
            b=$(entrada "Modificar $u" "Nuevo puesto:") || return
            salida=$(usermod -c "$a,$b" "$u" 2>&1); c=$? ;;
        pass)
            a=$(clave "Modificar $u" "Nueva contraseña:") || return
            b=$(clave "Modificar $u" "Repitela:") || return
            [[ -z $a || $a != "$b" ]] && { msg "Error" "No coinciden."; return; }
            salida=$(echo "$u:$a" | chpasswd 2>&1); c=$? ;;
        addg)
            items=()
            while read -r g; do [[ -n $g ]] && ! id -nG "$u" | grep -qw "$g" && items+=("$g" "" off); done < <(lista_grupos)
            (( ${#items[@]} )) || { msg "Grupos" "No hay mas grupos disponibles."; return; }
            sel=$(casillas "Modificar $u" "Departamentos a agregar:" "${items[@]}") || return
            [[ -z $sel ]] && return
            salida=$(usermod -aG "$(paste -sd, <<<"$sel")" "$u" 2>&1); c=$? ;;
        delg)
            items=()
            for g in $(id -nG "$u"); do [[ $g != "$(id -gn "$u")" ]] && items+=("$g" "Grupo secundario"); done
            (( ${#items[@]} )) || { msg "Grupos" "El usuario no pertenece a grupos secundarios."; return; }
            g=$(menu "Modificar $u" "¿De cual grupo lo quitas?" "${items[@]}") || return
            salida=$(gpasswd -d "$u" "$g" 2>&1); c=$? ;;
        shell)
            a=$(menu "Modificar $u" "Nueva shell:" /bin/bash "Normal" /bin/sh "Basica" /sbin/nologin "Sin acceso") || return
            salida=$(usermod -s "$a" "$u" 2>&1); c=$? ;;
        lock)
            if passwd -S "$u" | awk '{exit !($2=="L"||$2=="LK")}'; then
                salida=$(usermod -U "$u" 2>&1); c=$?; accion="desbloqueo"
            else
                salida=$(usermod -L "$u" 2>&1); c=$?; accion="bloqueo"
            fi ;;
        login)
            a=$(pedir_validado "Modificar $u" "Nuevo login:" "" "$NOMBRE_RE" "$MSG_NOMBRE") || return
            salida=$(usermod -l "$a" -d "/home/$a" -m "$u" 2>&1); c=$?
            (( c == 0 )) && groupmod -n "$a" "$u" 2>/dev/null ;;
    esac
    if (( c == 0 )); then
        registrar "MODIFICAR usuario $u: $accion"
        msg "Listo" "\Z2✔ Usuario $u actualizado ($accion).\Zn"
    else
        msg "Error" "No se pudo modificar:\n$salida"
    fi
}

usuario_consulta() {
    local u uid gecos sh grupos estado nombre puesto
    {
        printf "%-12s %6s  %-18s %-18s %-24s %-14s %s\n" LOGIN UID NOMBRE PUESTO DEPARTAMENTOS SHELL ESTADO
        printf '%.0s-' {1..108}; echo
        while IFS=: read -r u _ uid _ gecos _ sh; do
            nombre=${gecos%%,*}; puesto=${gecos#*,}; [[ $puesto == "$gecos" ]] && puesto=""
            grupos=$(id -nG "$u" | tr ' ' '\n' | grep -vx "$(id -gn "$u")" | paste -sd, -)
            estado=$(passwd -S "$u" 2>/dev/null | awk '{print ($2=="L"||$2=="LK")?"Bloqueado":"Activo"}')
            printf "%-12s %6s  %-18.18s %-18.18s %-24.24s %-14s %s\n" "$u" "$uid" "${nombre:--}" "${puesto:--}" "${grupos:--}" "$sh" "$estado"
        done < <(lista_usuarios)
    } > "$TMP/usuarios.txt"
    ver_archivo "Colaboradores registrados en el servidor" "$TMP/usuarios.txt"
    sino "Consulta" "¿Ver el detalle de un usuario?" || return
    u=$(elegir_usuario "Selecciona el usuario:") || return
    { echo "== id ==";               id "$u"; echo
      echo "== Contraseña (chage) =="; chage -l "$u"; echo
      echo "== Ultimos accesos ==";   last -n 5 "$u" 2>/dev/null | head -n 5; } > "$TMP/detalle.txt"
    ver_archivo "Detalle de $u" "$TMP/detalle.txt"
}

# ═════════════════════════════════════════════════════════════════════════════
#  1. GESTION · GRUPOS
# ═════════════════════════════════════════════════════════════════════════════
elegir_grupo() {
    local items=() g n
    while read -r g; do
        [[ -z $g ]] && continue
        n=$(getent group "$g" | cut -d: -f4 | tr ',' '\n' | grep -c .)
        items+=("$g" "GID $(getent group "$g" | cut -d: -f3) · $n miembros")
    done < <(lista_grupos)
    (( ${#items[@]} )) || { msg "Grupos" "No hay grupos creados."; return 1; }
    menu "Grupos" "$1" "${items[@]}"
}

grupo_alta() {
    local g gid salida sel u items=()
    g=$(pedir_validado "Alta de grupo" "Nombre del grupo / departamento:" "" "$NOMBRE_RE" "$MSG_NOMBRE") || return
    getent group "$g" >/dev/null && { msg "Error" "El grupo '$g' ya existe."; return; }
    gid=$(pedir_validado "Alta de grupo" "GID (deja vacio para asignar automatico):" "" '^[0-9]*$' "Solo numeros.") || return
    if salida=$(groupadd ${gid:+-g "$gid"} "$g" 2>&1); then
        registrar "ALTA grupo $g"
        while IFS=: read -r u _; do items+=("$u" "" off); done < <(lista_usuarios)
        if (( ${#items[@]} )) && sino "Alta de grupo" "Grupo $g creado. ¿Agregar miembros ahora?"; then
            sel=$(casillas "Alta de grupo" "Usuarios a agregar a $g:" "${items[@]}")
            while read -r u; do [[ -n $u ]] && gpasswd -a "$u" "$g" >/dev/null; done <<<"$sel"
        fi
        msg "Listo" "\Z2✔ Grupo $g creado.\Zn\n\nComando: groupadd ${gid:+-g $gid }$g"
    else
        msg "Error" "No se pudo crear:\n$salida"
    fi
}

grupo_baja() {
    local g salida c
    g=$(elegir_grupo "¿Que grupo daras de baja?") || return
    sino "Baja de grupo" "¿Eliminar el grupo '$g'?" || return
    salida=$(groupdel "$g" 2>&1); c=$?
    if (( c == 0 )); then
        registrar "BAJA grupo $g"
        msg "Listo" "\Z2✔ Grupo $g eliminado.\Zn\n\nComando: groupdel $g"
    elif (( c == 8 )); then
        msg "Error" "No se pudo: es el grupo principal de algun usuario.\nElimina o cambia ese usuario primero."
    else
        msg "Error" "No se pudo eliminar:\n$salida"
    fi
}

grupo_modificar() {
    local g accion sel u nuevo salida="" c=0 items=() miembros
    g=$(elegir_grupo "¿Que grupo quieres modificar?") || return
    accion=$(menu "Modificar $g" "¿Que deseas hacer?" \
        add "Agregar miembros" del "Quitar miembros" ren "Renombrar grupo" gid "Cambiar GID") || return
    miembros=$(getent group "$g" | cut -d: -f4 | tr ',' '\n')
    case $accion in
        add)
            while IFS=: read -r u _; do grep -qx "$u" <<<"$miembros" || items+=("$u" "" off); done < <(lista_usuarios)
            (( ${#items[@]} )) || { msg "Grupos" "Todos los usuarios ya son miembros."; return; }
            sel=$(casillas "Modificar $g" "Usuarios a agregar:" "${items[@]}") || return
            while read -r u; do [[ -n $u ]] && gpasswd -a "$u" "$g" >/dev/null; done <<<"$sel" ;;
        del)
            while read -r u; do [[ -n $u ]] && items+=("$u" "" off); done <<<"$miembros"
            (( ${#items[@]} )) || { msg "Grupos" "El grupo no tiene miembros."; return; }
            sel=$(casillas "Modificar $g" "Usuarios a quitar:" "${items[@]}") || return
            while read -r u; do [[ -n $u ]] && gpasswd -d "$u" "$g" >/dev/null; done <<<"$sel" ;;
        ren)
            nuevo=$(pedir_validado "Modificar $g" "Nuevo nombre:" "" "$NOMBRE_RE" "$MSG_NOMBRE") || return
            salida=$(groupmod -n "$nuevo" "$g" 2>&1); c=$? ;;
        gid)
            nuevo=$(pedir_validado "Modificar $g" "Nuevo GID:" "" '^[0-9]+$' "Solo numeros.") || return
            salida=$(groupmod -g "$nuevo" "$g" 2>&1); c=$? ;;
    esac
    if (( c == 0 )); then registrar "MODIFICAR grupo $g: $accion"; msg "Listo" "\Z2✔ Grupo $g actualizado.\Zn"
    else msg "Error" "$salida"; fi
}

grupo_consulta() {
    local g gid miembros prim
    {
        printf "%-18s %7s  %s\n" GRUPO GID "MIEMBROS"
        printf '%.0s-' {1..90}; echo
        while read -r g; do
            [[ -z $g ]] && continue
            gid=$(getent group "$g" | cut -d: -f3)
            prim=$(getent passwd | awk -F: -v gid="$gid" '$4==gid {print $1}')
            miembros=$( { getent group "$g" | cut -d: -f4 | tr ',' '\n'; echo "$prim"; } | grep . | sort -u | paste -sd, -)
            printf "%-18s %7s  %s\n" "$g" "$gid" "${miembros:--}"
        done < <(lista_grupos)
    } > "$TMP/grupos.txt"
    ver_archivo "Grupos / departamentos de la planta" "$TMP/grupos.txt"
}

inicializar_planta() {
    local d i modelos=(Sedan SUV Pickup) turnos=(Matutino Vespertino Nocturno) estados=(OK "En proceso" Retrabajo)
    sino "Inicializar planta" "Se crearan los grupos de cada departamento:\n\n\Z3${DEPARTAMENTOS[*]}\Zn\n\ny las carpetas $DIR_PLANTA/<depto> con archivos de ejemplo\n(util para probar los respaldos).\n\n¿Continuar?" || return
    for d in "${DEPARTAMENTOS[@]}"; do
        getent group "$d" >/dev/null || groupadd "$d"
        mkdir -p "$DIR_PLANTA/$d"
        chgrp "$d" "$DIR_PLANTA/$d"; chmod 2770 "$DIR_PLANTA/$d"
        {
            echo "folio,modelo,linea,turno,estado"
            for i in $(seq 1 50); do
                printf "%s-%04d,Nova %s,L%d,%s,%s\n" "${d:0:3}" "$i" "${modelos[i%3]}" $((i%4+1)) "${turnos[i%3]}" "${estados[i%3]}"
            done
        } > "$DIR_PLANTA/$d/reporte_${d}_$(date +%F).csv"
        echo "Carpeta compartida del departamento de $d - $EMPRESA" > "$DIR_PLANTA/$d/LEEME.txt"
    done
    mkdir -p "$DIR_RESPALDOS"
    registrar "Inicializo estructura de la planta"
    ls -l "$DIR_PLANTA" > "$TMP/planta.txt"
    ver_archivo "✔ Departamentos creados en $DIR_PLANTA" "$TMP/planta.txt"
}

# ═════════════════════════════════════════════════════════════════════════════
#  1. GESTION · PROCESOS
# ═════════════════════════════════════════════════════════════════════════════
procesos_usuario() {
    local items=() u activos
    activos=$(who | awk '{print $1}' | sort -u)
    for u in $activos; do items+=("$u" "● sesion activa"); done
    for u in root $(lista_usuarios | cut -d: -f1); do grep -qx "$u" <<<"$activos" || items+=("$u" "○"); done
    who > "$TMP/who.txt"
    u=$(menu "Procesos por usuario" "Sesiones activas:\n$(cat "$TMP/who.txt")\n\n¿De que usuario quieres ver los procesos?" "${items[@]}") || return
    ps -u "$u" -o pid,ppid,pcpu,pmem,stat,etime,args --sort=-pcpu 2>/dev/null | cut -c1-160 > "$TMP/ps.txt"
    ver_archivo "Procesos del usuario $u  (ps -u $u)" "$TMP/ps.txt"
    acciones_proceso
}

procesos_sistema() {
    { echo "Total de procesos: $(ps -e --no-headers | wc -l)"; echo
      ps -eo pid,user,pcpu,pmem,stat,etime,args --sort=-pcpu | head -n 31 | cut -c1-160; } > "$TMP/ps.txt"
    ver_archivo "Procesos del sistema — top 30 por CPU  (ps -eo ... --sort=-pcpu)" "$TMP/ps.txt"
    acciones_proceso
}

acciones_proceso() {
    local acc pid sen salida
    acc=$(menu "Procesos" "¿Que deseas hacer?" \
        top  "Ver en tiempo real (top)" \
        tree "Ver arbol de procesos (pstree)" \
        kill "Terminar un proceso (kill)") || return
    case $acc in
        top)  clear; if existe htop; then htop; else top; fi ;;
        tree) pstree -pu > "$TMP/tree.txt" 2>/dev/null || ps -ejH > "$TMP/tree.txt"; ver_archivo "Arbol de procesos" "$TMP/tree.txt" ;;
        kill)
            pid=$(pedir_validado "Terminar proceso" "PID del proceso:" "" '^[0-9]+$' "Escribe un numero de PID.") || return
            sen=$(menu "Terminar proceso" "Señal a enviar:" TERM "Cerrar amablemente (SIGTERM)" KILL "Forzar (SIGKILL)") || return
            if salida=$(kill "-$sen" "$pid" 2>&1); then
                registrar "KILL -$sen $pid"; msg "Listo" "\Z2✔ Señal $sen enviada al proceso $pid.\Zn"
            else msg "Error" "$salida"; fi ;;
    esac
}

# ═════════════════════════════════════════════════════════════════════════════
#  2. AUTOMATIZACION DE TAREAS · CRON / AT
# ═════════════════════════════════════════════════════════════════════════════
crear_scripts_ejemplo() {
    mkdir -p /var/log/planta
    cat > "$SCRIPT_ESTADO" <<'EOF'
#!/bin/bash
# NOVA MOTORS - Reporte de estado del servidor de planta
LOG=/var/log/planta/estado.log
CPU=$(cut -d' ' -f1-3 /proc/loadavg)
RAM=$(free -m | awk '/Mem:/ {printf "%d/%d MB", $3, $2}')
DISCO=$(df -h / | awk 'NR==2 {print $5}')
echo "$(date '+%F %T') | Carga: $CPU | RAM: $RAM | Disco /: $DISCO | Usuarios: $(who | wc -l)" >> "$LOG"
EOF
    cat > "$SCRIPT_RESPALDO" <<EOF
#!/bin/bash
# NOVA MOTORS - Respaldo automatico de la carpeta de produccion
DESTINO=$DIR_RESPALDOS/automaticos
mkdir -p "\$DESTINO"
tar -czf "\$DESTINO/produccion_\$(date +%F_%H%M).tar.gz" -C $DIR_PLANTA produccion 2>/dev/null
ls -1t "\$DESTINO"/produccion_*.tar.gz 2>/dev/null | tail -n +8 | xargs -r rm -f
echo "\$(date '+%F %T') Respaldo de produccion OK" >> /var/log/planta/respaldos.log
EOF
    chmod 755 "$SCRIPT_ESTADO" "$SCRIPT_RESPALDO"
}

# Pregunta que tarea programar. Deja el resultado en TAREA_CMD y TAREA_DESC
elegir_tarea() {
    local sel
    sel=$(menu "Tarea a programar" "¿Que tarea quieres programar?" \
        1 "Reporte de estado del servidor -> /var/log/planta/estado.log" \
        2 "Respaldo de produccion (tar.gz) -> /respaldos/automaticos" \
        3 "Limpiar archivos de /tmp con mas de 7 dias" \
        4 "Aviso de cambio de turno a todas las terminales" \
        5 "Actualizar paquetes del sistema (dnf)" \
        6 "Reiniciar el servidor" \
        7 "Escribir mi propio comando") || return 1
    case $sel in
        1) crear_scripts_ejemplo; TAREA_CMD=$SCRIPT_ESTADO;   TAREA_DESC="Reporte de estado del servidor" ;;
        2) crear_scripts_ejemplo; TAREA_CMD=$SCRIPT_RESPALDO; TAREA_DESC="Respaldo de produccion" ;;
        3) TAREA_CMD="find /tmp -type f -mtime +7 -delete"; TAREA_DESC="Limpiar /tmp" ;;
        4) TAREA_CMD="wall 'NOVA MOTORS: Cambio de turno en 15 minutos. Guarde su trabajo.'"; TAREA_DESC="Aviso de cambio de turno" ;;
        5) TAREA_CMD="dnf -y update"; TAREA_DESC="Actualizar paquetes" ;;
        6) TAREA_CMD="/sbin/shutdown -r now"; TAREA_DESC="Reiniciar el servidor" ;;
        7) TAREA_CMD=$(pedir_validado "Comando propio" "Comando a ejecutar (ruta completa recomendada):" "" '.+' "Escribe un comando.") || return 1
           TAREA_DESC=$(entrada "Comando propio" "Descripcion corta de la tarea:") || return 1
           TAREA_DESC=${TAREA_DESC:-Tarea personalizada} ;;
    esac
}

HORA_RE='^([01]?[0-9]|2[0-3]):[0-5][0-9]$'
FECHA_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
DIAS=(domingo lunes martes miercoles jueves viernes sabado)

# Pregunta cada cuando. Deja el resultado en CRON_EXPR y CRON_TEXTO
preguntar_horario_cron() {
    local tipo n h m d f hora
    tipo=$(menu "Horario" "¿Cada cuando se ejecutara?" \
        min    "Cada N minutos" \
        hora   "Cada hora" \
        dia    "Diario a una hora" \
        habil  "Dias habiles (lunes a viernes) a una hora" \
        semana "Un dia de la semana" \
        mes    "Un dia de cada mes" \
        fecha  "En una fecha especifica (dia y mes)" \
        manual "Expresion cron manual (5 campos)") || return 1
    case $tipo in
        min)  n=$(pedir_validado "Horario" "¿Cada cuantos minutos? (1-59)" 5 '^([1-9]|[1-5][0-9])$' "Numero entre 1 y 59.") || return 1
              CRON_EXPR="*/$n * * * *"; CRON_TEXTO="cada $n minutos"; return ;;
        hora) n=$(pedir_validado "Horario" "¿En que minuto de cada hora? (0-59)" 0 '^([0-9]|[1-5][0-9])$' "Numero entre 0 y 59.") || return 1
              CRON_EXPR="$n * * * *"; CRON_TEXTO="cada hora al minuto $n"; return ;;
        manual) CRON_EXPR=$(pedir_validado "Horario" "Expresion (min hora dia mes diaSemana):" "30 23 * * *" '^[^ ]+ [^ ]+ [^ ]+ [^ ]+ [^ ]+$' "Deben ser 5 campos.") || return 1
              CRON_TEXTO="cron '$CRON_EXPR'"; return ;;
    esac
    if [[ $tipo == fecha ]]; then
        f=$(pedir_validado "Horario" "Fecha (AAAA-MM-DD):" "$(date -d tomorrow +%F)" "$FECHA_RE" "Formato AAAA-MM-DD, ej. 2026-12-15.") || return 1
    fi
    hora=$(pedir_validado "Horario" "Hora (HH:MM, 24 horas):" "23:30" "$HORA_RE" "Formato HH:MM, ej. 23:30.") || return 1
    h=$((10#${hora%%:*})); m=$((10#${hora##*:}))
    case $tipo in
        dia)    CRON_EXPR="$m $h * * *";   CRON_TEXTO="diario a las $hora" ;;
        habil)  CRON_EXPR="$m $h * * 1-5"; CRON_TEXTO="lunes a viernes a las $hora" ;;
        semana) d=$(menu "Horario" "Dia de la semana:" 0 Domingo 1 Lunes 2 Martes 3 Miercoles 4 Jueves 5 Viernes 6 Sabado) || return 1
                CRON_EXPR="$m $h * * $d";  CRON_TEXTO="cada ${DIAS[d]} a las $hora" ;;
        mes)    d=$(pedir_validado "Horario" "Dia del mes (1-31):" 1 '^([1-9]|[12][0-9]|3[01])$' "Numero entre 1 y 31.") || return 1
                CRON_EXPR="$m $h $d * *";  CRON_TEXTO="el dia $d de cada mes a las $hora" ;;
        fecha)  CRON_EXPR="$m $h $((10#$(date -d "$f" +%d))) $((10#$(date -d "$f" +%m))) *"
                CRON_TEXTO="cada $(date -d "$f" +%d/%m) a las $hora" ;;
    esac
}

elegir_usuario_cron() {
    local items=(root "Administrador") u
    for u in $(lista_usuarios | cut -d: -f1); do items+=("$u" "Usuario"); done
    menu "Crontab" "¿Crontab de que usuario?" "${items[@]}"
}

# Lista las tareas del crontab: numero_linea|horario|comando|titulo
# (titulo = el que se escribio con el menu en la linea "# ADR | titulo | ..."; vacio si no tiene)
cron_entradas() {
    crontab -l -u "$1" 2>/dev/null | awk '
        /^# ADR \|/ {
            desc = substr($0, 8)
            sub(/^ +/, "", desc)
            split(desc, partes, " \\| ")
            d = partes[1]
            next
        }
        /^[[:space:]]*#/ || NF == 0 || /^[A-Z_]+=/ { d = ""; next }
        {
            if ($1 ~ /^@/) { h = $1; $1 = "" }
            else { h = $1" "$2" "$3" "$4" "$5; for (i = 1; i <= 5; i++) $i = "" }
            c = $0; sub(/^ +/, "", c)
            print NR "|" h "|" c "|" d
            d = ""
        }'
}

# Titulo automatico para tareas sin titulo: revisa el comando y, si es un script, su contenido
titulo_auto() {
    local cmd=$1 prog contenido
    prog=${cmd%% *}
    contenido=$cmd
    [[ -f $prog ]] && contenido+=$'\n'"$(head -n 60 "$prog" 2>/dev/null)"
    if   grep -qE 'tar +-?[a-zA-Z]*c[a-zA-Z]*z|tar .*--gzip|\.tar\.gz|\.tgz' <<<"$contenido"; then echo "Respaldo con tar + gzip"
    elif grep -qE 'tar +-?[a-zA-Z]*c[a-zA-Z]*j|tar .*--bzip2|\.tar\.bz2' <<<"$contenido"; then echo "Respaldo con tar + bzip2"
    elif grep -qE '(^|[ /])tar ' <<<"$contenido";      then echo "Respaldo con tar"
    elif grep -qE '(^|[ /])rsync ' <<<"$contenido";    then echo "Sincronizacion con rsync"
    elif grep -qE '(^|[ /])(xfsdump|dump) ' <<<"$contenido"; then echo "Respaldo con dump"
    elif grep -qE 'find .*-delete|(^|[ /])rm ' <<<"$contenido"; then echo "Limpieza de archivos"
    elif grep -qE '(^|[ /])wall ' <<<"$contenido";     then echo "Aviso a las terminales"
    elif grep -qE '(dnf|yum) .*(update|upgrade)' <<<"$contenido"; then echo "Actualizacion del sistema"
    elif grep -qE 'shutdown|reboot' <<<"$contenido";   then echo "Reinicio del servidor"
    elif grep -qE 'loadavg|free -|df -' <<<"$contenido"; then echo "Reporte de estado del servidor"
    else echo "Tarea: $(basename "$prog")"
    fi
}

# Traduce el horario de cron a español (30 23 * * * -> diario a las 23:30)
describir_cron() {
    local m h dom mes dow hora dias=(dom lun mar mie jue vie sab dom)
    [[ $1 == @reboot ]] && { echo "al encender el servidor"; return; }
    [[ $1 == @* ]] && { echo "${1#@}"; return; }
    read -r m h dom mes dow <<<"$1"
    [[ $m =~ ^[0-9]+$ && $h =~ ^[0-9]+$ ]] && printf -v hora "%02d:%02d" "$((10#$h))" "$((10#$m))"
    if   [[ $m == \*/* && $h == \* && $dom == \* && $mes == \* && $dow == \* ]]; then echo "cada ${m#*/} minutos"
    elif [[ $m =~ ^[0-9]+$ && $h == \* && $dom$mes$dow == '***' ]];           then echo "cada hora (minuto $m)"
    elif [[ -n $hora && $dom$mes$dow == '***' ]];                               then echo "diario a las $hora"
    elif [[ -n $hora && $dom$mes == '**' && $dow == 1-5 ]];                     then echo "lun a vie a las $hora"
    elif [[ -n $hora && $dom$mes == '**' && $dow == 1-6 ]];                     then echo "lun a sab a las $hora"
    elif [[ -n $hora && $dom$mes == '**' && $dow =~ ^[0-7]$ ]];                 then echo "cada ${dias[dow]} a las $hora"
    elif [[ -n $hora && $dom =~ ^[0-9]+$ && $mes == \* && $dow == \* ]];        then echo "dia $dom de cada mes, $hora"
    elif [[ -n $hora && $dom =~ ^[0-9]+$ && $mes =~ ^[0-9]+$ && $dow == \* ]];  then printf "el %d/%02d a las %s\n" "$dom" "$((10#$mes))" "$hora"
    else echo "$1"
    fi
}

cron_listar() {
    local u lineas n ln h c d items=() sel titulo
    u=$(elegir_usuario_cron) || return
    lineas=$(cron_entradas "$u")
    {
        printf "%-3s %-15s %-24s %-32s %s\n" "#" HORARIO "CUANDO" TAREA COMANDO
        printf '%.0s-' {1..125}; echo
        n=0
        while IFS='|' read -r ln h c d; do
            [[ -z $ln ]] && continue; n=$((n+1))
            titulo=${d:-$(titulo_auto "$c")*}
            printf "%-3s %-15s %-24s %-32.32s %s\n" "$n" "$h" "$(describir_cron "$h")" "$titulo" "$c"
        done <<<"$lineas"
        (( n )) || echo "Sin tareas programadas"
        echo; echo "* = titulo automatico (la tarea no tiene titulo). Para ponerle uno: Cron · Poner titulo a una tarea"
        echo "Servicio crond: $(systemctl is-active crond 2>/dev/null)"
    } > "$TMP/cron.txt"
    ver_archivo "Tareas cron de $u   (crontab -l -u $u)" "$TMP/cron.txt"
    [[ -z $lineas ]] && return
    sino "Cron" "¿Eliminar alguna tarea?" || return
    while IFS='|' read -r ln h c d; do items+=("$ln" "$h  ${d:-$(titulo_auto "$c")}"); done <<<"$lineas"
    sel=$(menu "Eliminar tarea" "¿Cual tarea eliminas?" "${items[@]}") || return
    crontab -l -u "$u" | awk -v L="$sel" 'NR==L-1 && /^# ADR \|/ {next} NR==L {next} {print}' | crontab -u "$u" -
    registrar "CRON eliminado ($u) linea $sel"
    msg "Listo" "\Z2✔ Tarea eliminada.\Zn"
}

# Pone o cambia el titulo de una tarea (escribe la linea "# ADR | titulo | cuando" arriba de ella)
cron_titulo() {
    local u lineas ln h c d items=() sel titulo actual
    u=$(elegir_usuario_cron) || return
    lineas=$(cron_entradas "$u")
    [[ -z $lineas ]] && { msg "Cron" "El usuario $u no tiene tareas programadas."; return; }
    while IFS='|' read -r ln h c d; do
        items+=("$ln" "$h  ${d:-[sin titulo]}  ${c:0:40}")
    done <<<"$lineas"
    sel=$(menu "Poner titulo" "¿A que tarea le pones titulo?" "${items[@]}") || return
    IFS='|' read -r ln h c d <<<"$(grep "^$sel|" <<<"$lineas")"
    actual=${d:-$(titulo_auto "$c")}
    titulo=$(pedir_validado "Poner titulo" "Tarea: $c\nCuando: $(describir_cron "$h")\n\nTitulo de la tarea:" "$actual" '^[^|]+$' "Escribe un titulo (sin el caracter |).") || return
    crontab -l -u "$u" | awk -v L="$sel" -v T="# ADR | $titulo | $(describir_cron "$h")" '
        NR == L-1 && /^# ADR \|/ { next }
        NR == L { print T }
        { print }' | crontab -u "$u" -
    registrar "CRON titulo ($u) linea $sel: $titulo"
    msg "Listo" "\Z2✔ Titulo guardado:\Zn $titulo\n\nSe agrego al crontab de $u la linea:\n# ADR | $titulo | $(describir_cron "$h")"
}

cron_programar() {
    local u
    elegir_tarea || return
    preguntar_horario_cron || return
    u=$(elegir_usuario_cron) || return
    sino "Nueva tarea cron" "\Z3Tarea:\Zn   $TAREA_DESC\n\Z3Cuando:\Zn  $CRON_TEXTO   ($CRON_EXPR)\n\Z3Usuario:\Zn $u\n\Z3Comando:\Zn $TAREA_CMD\n\n¿Programar?" || return
    { crontab -l -u "$u" 2>/dev/null
      echo "# ADR | $TAREA_DESC | $CRON_TEXTO"
      echo "$CRON_EXPR ${TAREA_CMD//%/\\%}"; } | crontab -u "$u" -
    systemctl enable --now crond >/dev/null 2>&1
    registrar "CRON programado ($u): $CRON_EXPR $TAREA_CMD"
    msg "Listo" "\Z2✔ Tarea programada:\Zn $CRON_TEXTO\n\nLinea agregada al crontab de $u:\n$CRON_EXPR $TAREA_CMD"
}

cron_ejemplos() {
    sino "Tareas de ejemplo" "Se instalaran 2 tareas de ejemplo en el crontab de root:\n\n 1. \Z3Reporte de estado del servidor\Zn cada 30 minutos\n    -> $SCRIPT_ESTADO\n\n 2. \Z3Respaldo de produccion\Zn de lunes a sabado a las 23:30\n    -> $SCRIPT_RESPALDO\n\n¿Instalar?" || return
    crear_scripts_ejemplo
    { crontab -l -u root 2>/dev/null | grep -v -e "$SCRIPT_ESTADO" -e "$SCRIPT_RESPALDO" -e "Ejemplo:"
      echo "# ADR | Ejemplo: reporte de estado del servidor | cada 30 minutos"
      echo "*/30 * * * * $SCRIPT_ESTADO"
      echo "# ADR | Ejemplo: respaldo de produccion | lunes a sabado a las 23:30"
      echo "30 23 * * 1-6 $SCRIPT_RESPALDO"; } | crontab -u root -
    systemctl enable --now crond >/dev/null 2>&1
    "$SCRIPT_ESTADO"
    registrar "CRON: tareas de ejemplo instaladas"
    msg "Listo" "\Z2✔ Tareas de ejemplo instaladas.\Zn\n\nSe ejecuto el reporte una vez para probar:\n\n$(tail -n 1 /var/log/planta/estado.log)"
}

at_servicio() {
    existe at || { msg "Error" "El comando 'at' no esta instalado (dnf install at)."; return 1; }
    systemctl is-active --quiet atd 2>/dev/null || systemctl enable --now atd >/dev/null 2>&1
    return 0
}

# Lista los trabajos de at: id|fecha|usuario|comando
at_trabajos() {
    local id resto cmd
    atq | sort -n | while read -r id resto; do
        cmd=$(at -c "$id" 2>/dev/null | awk '/^}$/ {buf=""; f=1; next} f && NF {buf = buf (buf ? " ; " : "") $0} END {print buf}')
        echo "$id|$(awk '{print $1" "$2" "$3" "$4" "$5}' <<<"$resto")|$(awk '{print $NF}' <<<"$resto")|$cmd"
    done
}

at_listar() {
    local lista id f u c items=() sel salida
    at_servicio || return
    lista=$(at_trabajos)
    {
        printf "%-5s %-26s %-10s %s\n" ID "FECHA DE EJECUCION" USUARIO COMANDO
        printf '%.0s-' {1..110}; echo
        while IFS='|' read -r id f u c; do [[ -n $id ]] && printf "%-5s %-26s %-10s %s\n" "$id" "$f" "$u" "$c"; done <<<"$lista"
        [[ -z $lista ]] && echo "No hay tareas pendientes"
    } > "$TMP/at.txt"
    ver_archivo "Tareas programadas con at (una sola vez)   (atq)" "$TMP/at.txt"
    [[ -z $lista ]] && return
    sino "At" "¿Cancelar alguna tarea?" || return
    while IFS='|' read -r id f u c; do items+=("$id" "$f  ${c:0:45}"); done <<<"$lista"
    sel=$(menu "Cancelar tarea" "¿Cual?" "${items[@]}") || return
    if salida=$(atrm "$sel" 2>&1); then registrar "AT cancelada #$sel"; msg "Listo" "\Z2✔ Tarea #$sel cancelada.\Zn"
    else msg "Error" "$salida"; fi
}

at_programar() {
    local cuando n f hora momento salida
    at_servicio || return
    elegir_tarea || return
    cuando=$(menu "At" "¿Cuando se ejecutara?" \
        min "Dentro de N minutos" hoy "Hoy a una hora" man "Mañana a una hora" fecha "En una fecha y hora especificas") || return
    case $cuando in
        min) n=$(pedir_validado "At" "¿Dentro de cuantos minutos?" 2 '^[1-9][0-9]*$' "Escribe un numero mayor a 0.") || return
             momento=$(date -d "+$n min" '+%Y-%m-%d %H:%M') ;;
        *)   case $cuando in
                 hoy)   f=$(date +%F) ;;
                 man)   f=$(date -d tomorrow +%F) ;;
                 fecha) f=$(pedir_validado "At" "Fecha (AAAA-MM-DD):" "$(date +%F)" "$FECHA_RE" "Formato AAAA-MM-DD.") || return ;;
             esac
             hora=$(pedir_validado "At" "Hora (HH:MM, 24 horas):" "$(date -d '+5 min' +%H:%M)" "$HORA_RE" "Formato HH:MM.") || return
             momento="$f $hora" ;;
    esac
    if ! date -d "$momento" >/dev/null 2>&1 || (( $(date -d "$momento" +%s) <= $(date +%s) )); then
        msg "Error" "La fecha $momento no es valida o ya paso."; return
    fi
    sino "Nueva tarea at" "\Z3Tarea:\Zn   $TAREA_DESC\n\Z3Cuando:\Zn  ${DIAS[$(date -d "$momento" +%w)]} $(date -d "$momento" '+%d/%m/%Y a las %H:%M')\n\Z3Comando:\Zn $TAREA_CMD\n\n¿Programar?" || return
    if salida=$(echo "$TAREA_CMD" | at -t "$(date -d "$momento" +%Y%m%d%H%M)" 2>&1); then
        registrar "AT programado $momento: $TAREA_CMD"
        msg "Listo" "\Z2✔ Tarea programada para el $(date -d "$momento" '+%d/%m/%Y %H:%M').\Zn\n\n$(tail -n 1 <<<"$salida")"
    else
        msg "Error" "No se pudo programar:\n$salida"
    fi
}

# ═════════════════════════════════════════════════════════════════════════════
#  3. RESPALDO DE LA INFORMACION
# ═════════════════════════════════════════════════════════════════════════════
# Si la carpeta de origen no existe: explica y, si es la de la planta, ofrece crearla
origen_no_existe() {
    if [[ $1 == "$DIR_PLANTA"* ]]; then
        sino "Carpeta no encontrada" "La carpeta $1 no existe todavia.\n\n$DIR_PLANTA se crea con:\nGestion -> Inicializar estructura de la planta.\n\n¿Crearla ahora?" \
            && inicializar_planta && [[ -d $1 ]] && return 0
    else
        msg "Error" "La carpeta $1 no existe.\nRevisa la ruta (ej. /home o /etc)."
    fi
    return 1
}

pedir_origen_destino() {   # deja el resultado en ORIGEN y DESTINO
    local def=$DIR_PLANTA; [[ -d $def ]] || def=/home
    ORIGEN=$(entrada "Respaldo" "¿Que carpeta vas a respaldar?" "$def") || return 1
    ORIGEN=$(realpath -m "$ORIGEN")
    [[ -d $ORIGEN ]] || origen_no_existe "$ORIGEN" || return 1
    DESTINO=$(entrada "Respaldo" "¿En que ruta se depositara el respaldo?" "$DIR_RESPALDOS") || return 1
    DESTINO=$(realpath -m "$DESTINO")
    [[ $DESTINO == "$ORIGEN" || $DESTINO == "$ORIGEN"/* ]] && { msg "Error" "El destino no puede estar dentro de la carpeta que respaldas."; return 1; }
    mkdir -p "$DESTINO"
}

respaldo_tar() {   # $1 = gz | bz2
    local ext letra nombre accion base archivo total inicio orig comp ahorro
    if [[ $1 == gz ]]; then ext=".tar.gz"; letra=z; nombre=gzip; else ext=".tar.bz2"; letra=j; nombre=bzip2; fi
    accion=$(menu "tar + $nombre" "¿Que deseas hacer?" \
        crear "Crear respaldo (tar + $nombre)" restaurar "Restaurar un respaldo" ver "Ver contenido de un respaldo") || return
    [[ $accion != crear ]] && { tar_restaurar "$ext" "$accion"; return; }

    pedir_origen_destino || return
    base=$(basename "$ORIGEN")
    archivo="$DESTINO/respaldo_${base}_$(date +%Y%m%d_%H%M%S)$ext"
    total=$(find "$ORIGEN" | wc -l)
    inicio=$(date +%s)
    # La barra avanza con cada archivo que tar va agregando (-v)
    ( tar -c${letra}vf "$archivo" -C "$(dirname "$ORIGEN")" "$base" 2>"$TMP/tar_err" \
        | awk -v t="$total" '{n++; p=int(n*100/t); if (p>100) p=100; print p; fflush()}'; echo 100 ) \
        | dialog --colors --backtitle "$BACKTITLE" --title " tar + $nombre " \
                 --gauge "Comprimiendo $ORIGEN ($total elementos)\n-> $archivo\n\n\Z3\$ tar -c${letra}vf $archivo -C $(dirname "$ORIGEN") $base\Zn" 12 90 0
    if [[ ! -s $archivo ]]; then msg "Error" "tar termino con error:\n$(cat "$TMP/tar_err")"; return; fi
    orig=$(du -sb "$ORIGEN" | cut -f1); comp=$(stat -c%s "$archivo")
    ahorro=$(awk -v o="$orig" -v c="$comp" 'BEGIN{ if (o>0) printf "%.1f %%", 100-c*100/o; else print "-" }')
    registrar "RESPALDO tar.$1 $ORIGEN -> $archivo"
    msg "✔ Respaldo completado" "\Z3Archivo:\Zn           $archivo\n\Z3Tamaño original:\Zn   $(tam "$orig")\n\Z3Tamaño comprimido:\Zn \Z2$(tam "$comp")\Zn\n\Z3Ahorro:\Zn            $ahorro\n\Z3Tiempo:\Zn            $(( $(date +%s) - inicio )) s"
}

tar_restaurar() {   # $1 = extension  $2 = restaurar | ver
    local carpeta items=() a arch destino salida
    carpeta=$(entrada "Respaldo" "Carpeta donde estan los respaldos:" "$DIR_RESPALDOS") || return
    while read -r a; do
        [[ -n $a ]] && items+=("$a" "$(tam "$(stat -c%s "$a")")  $(date -r "$a" '+%d/%m/%Y %H:%M')")
    done < <(find "$carpeta" -type f -name "*$1" -printf '%T@ %p\n' 2>/dev/null | sort -rn | cut -d' ' -f2-)
    (( ${#items[@]} )) || { msg "Respaldo" "No se encontraron archivos $1 en $carpeta"; return; }
    arch=$(menu "Respaldo" "Selecciona el respaldo:" "${items[@]}") || return
    if [[ $2 == ver ]]; then tar -tvf "$arch" > "$TMP/tar.txt"; ver_archivo "Contenido de $(basename "$arch")  (tar -tvf)" "$TMP/tar.txt"; return; fi
    destino=$(entrada "Restaurar" "¿En que carpeta se restaurara?" "/tmp/restauracion") || return
    mkdir -p "$destino"
    sino "Restaurar" "Se extraera en $destino (los archivos iguales se sobrescriben).\n¿Continuar?" || return
    info_box "Restaurar" "Extrayendo $(basename "$arch")..."
    if salida=$(tar -xf "$arch" -C "$destino" 2>&1); then
        registrar "RESTAURAR $arch -> $destino"
        ls -la "$destino" > "$TMP/rest.txt"
        ver_archivo "✔ Restaurado en $destino   (tar -xf $arch -C $destino)" "$TMP/rest.txt"
    else msg "Error" "$salida"; fi
}

respaldo_rsync() {
    local origen destino remoto opciones=() sel c
    existe rsync || { msg "Error" "rsync no esta instalado (dnf install rsync)."; return; }
    msg "rsync" "rsync sincroniza carpetas: la primera vez copia todo\ny despues solo los cambios.\n\nEl destino puede ser local o remoto (usuario@servidor:/ruta)."
    origen=$(entrada "rsync" "¿Que carpeta vas a respaldar?" "$DIR_PLANTA") || return
    origen=$(realpath -m "$origen")
    [[ -d $origen ]] || origen_no_existe "$origen" || return
    remoto=$(menu "rsync" "¿Destino local o en otro servidor?" local "Local (disco, USB, otra carpeta)" ssh "Remoto por SSH") || return
    if [[ $remoto == ssh ]]; then
        destino=$(pedir_validado "rsync" "Destino remoto (usuario@ip:/ruta):" "" '^[^@ ]+@[^: ]+:.+' "Formato usuario@ip:/ruta") || return
    else
        destino=$(entrada "rsync" "¿En que ruta se depositara?" "$DIR_RESPALDOS/rsync") || return
        mkdir -p "$destino"
    fi
    # (los nombres de las casillas no pueden empezar con "-" porque dialog los toma como sus opciones)
    sel=$(casillas "rsync" "Opciones (puedes no marcar ninguna):" \
        espejo    "Modo espejo (--delete): borra en destino lo que ya no esta en origen" off \
        comprimir "Comprimir durante la transferencia (-z)" "$([[ $remoto == ssh ]] && echo on || echo off)" \
        simular   "Simulacion (--dry-run): muestra que haria sin copiar" off) || return
    while read -r c; do
        case $c in
            espejo)    opciones+=(--delete) ;;
            comprimir) opciones+=(-z) ;;
            simular)   opciones+=(--dry-run) ;;
        esac
    done <<<"$sel"
    en_vivo "Sincronizando con rsync" rsync -avh --stats "${opciones[@]}" "${origen%/}" "${destino%/}/"
    c=$?
    if (( c == 0 )); then registrar "RESPALDO rsync $origen -> $destino ${opciones[*]}"; msg "Listo" "\Z2✔ Sincronizacion completada en $destino\Zn"
    else msg "Error" "rsync termino con codigo $c"; fi
}

# -- dump / restore con USB ----------------------------------------------------
detectar_usb() {   # imprime: dispositivo|tamaño|fstype|montaje|modelo  (particiones de discos USB)
    local linea NAME TYPE TRAN RM SIZE FSTYPE MOUNTPOINT PKNAME MODEL
    declare -A usb
    while read -r linea; do
        eval "$linea"
        [[ $TYPE == disk && ( $TRAN == usb || $RM == 1 ) ]] && usb[$NAME]="$MODEL"
    done < <(lsblk -Ppno NAME,TYPE,TRAN,RM,SIZE,FSTYPE,MOUNTPOINT,PKNAME,MODEL 2>/dev/null)
    while read -r linea; do
        eval "$linea"
        if [[ $TYPE == part && -n ${usb[$PKNAME]+x} ]] || [[ $TYPE == disk && -n ${usb[$NAME]+x} && -n $FSTYPE ]]; then
            echo "$NAME|$SIZE|${FSTYPE:-sin formato}|$MOUNTPOINT|${usb[$PKNAME]:-${usb[$NAME]}}"
        fi
    done < <(lsblk -Ppno NAME,TYPE,TRAN,RM,SIZE,FSTYPE,MOUNTPOINT,PKNAME,MODEL 2>/dev/null)
}

preparar_usb() {   # deja el punto de montaje en USB_DIR
    local lista items=() dev tam fs mnt mod sel salida
    lista=$(detectar_usb)
    while IFS='|' read -r dev tam fs mnt mod; do
        [[ -n $dev ]] && items+=("$dev" "$tam $fs $mod${mnt:+  (montada en $mnt)}")
    done <<<"$lista"
    items+=(manual "Usar una carpeta / punto de montaje manual" buscar "Volver a buscar USB")
    [[ -z $lista ]] && msg "USB" "No se detecto ninguna USB.\nConectala a la VM (en UTM/VirtualBox: menu de USB)\ny elige 'Volver a buscar USB'."
    sel=$(menu "USB de respaldo" "Selecciona la USB:" "${items[@]}") || return 1
    case $sel in
        buscar) preparar_usb; return ;;
        manual) USB_DIR=$(entrada "USB" "Ruta donde esta montada la USB:" "/mnt") || return 1; return 0 ;;
    esac
    IFS='|' read -r dev tam fs mnt mod <<<"$(grep "^$sel|" <<<"$lista")"
    if [[ $fs == vfat || $fs == exfat || $fs == "sin formato" ]]; then
        if sino "USB" "La USB esta en $fs. FAT32 limita cada archivo a 4 GB\ny no guarda permisos de Linux; para respaldar el sistema completo\nse recomienda ext4.\n\n\Z1¿Formatear $dev como ext4? (SE BORRA TODO SU CONTENIDO)\Zn"; then
            [[ $(entrada "USB" "Escribe FORMATEAR para confirmar:") == FORMATEAR ]] || return 1
            [[ -n $mnt ]] && umount "$dev"
            info_box "USB" "Formateando $dev como ext4..."
            salida=$(mkfs.ext4 -F -L RESPALDO "$dev" 2>&1) || { msg "Error" "$salida"; return 1; }
            registrar "USB $dev formateada ext4"; mnt=""
        fi
    fi
    if [[ -n $mnt ]]; then USB_DIR=$mnt; return 0; fi
    mkdir -p "$PUNTO_USB"
    salida=$(mount "$dev" "$PUNTO_USB" 2>&1) || { msg "Error" "No se pudo montar $dev:\n$salida"; return 1; }
    USB_DIR=$PUNTO_USB
    msg "USB" "\Z2✔ USB $dev montada en $PUNTO_USB\Zn"
}

respaldo_dump() {
    local accion carpeta salida
    accion=$(menu "dump / restore" "¿Que deseas hacer?" \
        dump    "Respaldar el sistema completo a la USB (dump)" \
        restore "Restaurar desde la USB (restore)" \
        ver     "Ver contenido de un respaldo de la USB" \
        umount  "Desmontar / expulsar la USB") || return
    if [[ $accion == umount ]]; then
        if salida=$(umount "$PUNTO_USB" 2>&1); then msg "USB" "\Z2✔ USB desmontada, ya puedes retirarla.\Zn"; else msg "Error" "$salida"; fi
        return
    fi
    preparar_usb || return
    carpeta="$USB_DIR/respaldo_sistema"; mkdir -p "$carpeta"
    if [[ $accion == dump ]]; then dump_crear "$carpeta"; else dump_restaurar "$carpeta" "$accion"; fi
}

dump_crear() {
    local carpeta=$1 items=() t s f z u sel libre marca nombre arch
    findmnt -rno TARGET,SOURCE,FSTYPE,SIZE,USED -t xfs,ext2,ext3,ext4 > "$TMP/fs.txt"
    [[ -s $TMP/fs.txt ]] || { msg "Error" "No se encontraron sistemas de archivos xfs/ext montados."; return; }
    while read -r t s f z u; do
        items+=("$t" "$f · $s · $u usados de $z" "$([[ $t == / || $t == /boot ]] && echo on || echo off)")
    done < "$TMP/fs.txt"
    sel=$(casillas "dump" "¿Que particiones respaldar?\n(sistema completo = / y /boot)" "${items[@]}") || return
    [[ -z $sel ]] && return
    libre=$(df -h --output=avail "$carpeta" | tail -n 1)
    sino "dump" "Espacio libre en la USB: \Z3$libre\Zn\nParticiones: $(paste -sd' ' <<<"$sel")\n\nEsto puede tardar varios minutos. ¿Iniciar respaldo?" || return
    marca=$(date +%Y%m%d_%H%M)
    while read -r t; do
        [[ -z $t ]] && continue
        f=$(awk -v t="$t" '$1==t {print $3}' "$TMP/fs.txt")
        nombre=$([[ $t == / ]] && echo raiz || echo "${t#/}" | tr / _)
        if [[ $f == xfs ]]; then
            existe xfsdump || { msg "Error" "xfsdump no esta instalado (dnf install xfsdump)."; continue; }
            arch="$carpeta/${nombre}_$marca.xfsdump"
            en_vivo "xfsdump de $t → $arch" xfsdump -l 0 -L "$EMPRESA $nombre" -M USB -f "$arch" "$t"
        else
            existe dump || { msg "Error" "dump no esta instalado (dnf install dump)."; continue; }
            arch="$carpeta/${nombre}_$marca.dump"
            en_vivo "dump de $t → $arch" dump -0u -f "$arch" "$t"
        fi
        if [[ -s $arch ]]; then registrar "DUMP $t -> $arch"; msg "dump" "\Z2✔ $t respaldado:\Zn $arch ($(tam "$(stat -c%s "$arch")"))"
        else msg "Error" "Fallo el respaldo de $t."; fi
    done <<<"$sel"
    sync
}

dump_restaurar() {
    local carpeta=$1 items=() a arch destino
    while read -r a; do [[ -n $a ]] && items+=("$a" "$(tam "$(stat -c%s "$carpeta/$a")")"); done \
        < <(ls -1t "$carpeta" 2>/dev/null | grep -E '\.(xfsdump|dump)$')
    (( ${#items[@]} )) || { msg "Restore" "No hay respaldos en $carpeta"; return; }
    a=$(menu "Restore" "Selecciona el respaldo:" "${items[@]}") || return
    arch="$carpeta/$a"
    if [[ $2 == ver ]]; then
        if [[ $arch == *.xfsdump ]]; then xfsrestore -t -f "$arch" 2>/dev/null | head -n 300 > "$TMP/dump.txt"
        else restore -tf "$arch" 2>/dev/null | head -n 300 > "$TMP/dump.txt"; fi
        ver_archivo "Contenido de $a" "$TMP/dump.txt"; return
    fi
    msg "Restore" "Por seguridad la restauracion se hace en una carpeta aparte.\nPara recuperar el sistema completo se arranca desde un Live USB,\nse monta el disco nuevo y se restaura ahi (ej. /mnt/sysimage)."
    destino=$(entrada "Restore" "Carpeta destino de la restauracion:" "/restauracion") || return
    if [[ $destino == / ]] && [[ $(entrada "Restore" "Restaurar sobre / sobrescribe el sistema. Escribe CONFIRMAR:") != CONFIRMAR ]]; then return; fi
    mkdir -p "$destino"
    if [[ $arch == *.xfsdump ]]; then en_vivo "xfsrestore → $destino" xfsrestore -f "$arch" "$destino"
    else (cd "$destino" && en_vivo "restore → $destino" restore -rvf "$arch"); fi
    registrar "RESTORE $arch -> $destino"
    msg "Restore" "Restauracion terminada en $destino"
}

listar_respaldos() {
    local carpeta d n t
    carpeta=$(entrada "Respaldos" "Carpeta de respaldos:" "$DIR_RESPALDOS") || return
    {
        echo "-- Archivos: tar.gz, tar.bz2, dump, xfsdump --"
        printf "%-10s %-17s %s\n" TAMAÑO FECHA ARCHIVO; printf '%.0s-' {1..90}; echo
        find "$carpeta" -type f \( -name '*.tar.gz' -o -name '*.tar.bz2' -o -name '*.dump' -o -name '*.xfsdump' \) \
            -printf '%T@ %s %p\n' 2>/dev/null | sort -rn | while read -r _ s p; do
                printf "%-10s %-17s %s\n" "$(tam "$s")" "$(date -r "$p" '+%d/%m/%Y %H:%M')" "${p#"$carpeta"/}"; done
        echo
        # rsync no crea un archivo sino una carpeta espejo: se listan las carpetas dentro de <carpeta>/rsync
        echo "-- Sincronizaciones rsync (carpetas espejo) --"
        printf "%-10s %-17s %-9s %s\n" TAMAÑO "ULTIMA SYNC" ARCHIVOS CARPETA; printf '%.0s-' {1..90}; echo
        n=0
        for d in "$carpeta"/rsync/*/; do
            [[ -d $d ]] || continue
            d=${d%/}; n=$((n+1))
            # el ctime no se conserva con -a, asi que marca la ultima vez que rsync escribio algo
            t=$(find "$d" -printf '%C@\n' 2>/dev/null | sort -rn | head -n 1)
            printf "%-10s %-17s %-9s %s\n" "$(tam "$(du -sb "$d" | cut -f1)")" \
                "$(date -d "@${t%.*}" '+%d/%m/%Y %H:%M')" "$(find "$d" -type f | wc -l)" "${d#"$carpeta"/}"
        done
        (( n )) || echo "No hay respaldos rsync en $carpeta/rsync"
    } > "$TMP/resp.txt"
    ver_archivo "Respaldos en $carpeta" "$TMP/resp.txt"
}

# ═════════════════════════════════════════════════════════════════════════════
#  4. SEGURIDAD · MONITOREO
# ═════════════════════════════════════════════════════════════════════════════
usuario_grafico() { [[ -n ${SUDO_USER:-} && $SUDO_USER != root ]] && echo "$SUDO_USER"; }
hay_escritorio()  { [[ -n ${DISPLAY:-} || -n ${WAYLAND_DISPLAY:-} || -e /tmp/.X11-unix/X0 ]]; }

entorno_grafico() {   # arma ENVG con las variables para abrir ventanas en el escritorio del usuario
    local u run
    ENVG=("DISPLAY=${DISPLAY:-:0}")
    [[ -n ${XAUTHORITY:-} ]] && ENVG+=("XAUTHORITY=$XAUTHORITY")
    [[ -n ${WAYLAND_DISPLAY:-} ]] && ENVG+=("WAYLAND_DISPLAY=$WAYLAND_DISPLAY")
    u=$(usuario_grafico)
    if [[ -n $u ]]; then
        run="/run/user/$(id -u "$u")"
        ENVG+=("XDG_RUNTIME_DIR=$run" "DBUS_SESSION_BUS_ADDRESS=unix:path=$run/bus")
        [[ -z ${WAYLAND_DISPLAY:-} && -e $run/wayland-0 ]] && ENVG+=("WAYLAND_DISPLAY=wayland-0")
    fi
}

abrir_navegador() {
    local u abridor
    hay_escritorio || { msg "Navegador" "No se detecto escritorio grafico.\nAbre $1 desde un navegador (cambia localhost por la IP del servidor)."; return; }
    for abridor in xdg-open firefox google-chrome; do existe "$abridor" && break; done
    entorno_grafico; u=$(usuario_grafico)
    if [[ -n $u ]]; then sudo -u "$u" env "${ENVG[@]}" setsid "$abridor" "$1" >/dev/null 2>&1 &
    else env "${ENVG[@]}" setsid "$abridor" "$1" >/dev/null 2>&1 &
    fi
}

lanzar_wireshark() {
    local u
    entorno_grafico; u=$(usuario_grafico)
    # permite que root abra ventanas en el escritorio del usuario (X11/Wayland)
    [[ -n $u ]] && existe xhost && sudo -u "$u" env "${ENVG[@]}" xhost +si:localuser:root >/dev/null 2>&1
    mkdir -p /tmp/runtime-root; chmod 700 /tmp/runtime-root
    env "${ENVG[@]}" XDG_RUNTIME_DIR=/tmp/runtime-root setsid wireshark "$@" >/dev/null 2>&1 &
}

asegurar_servicios() {   # arranca los servicios indicados; regresa 1 si alguno falla
    local s todo=0 rep=""
    for s in "$@"; do
        if ! systemctl is-active --quiet "$s"; then
            systemctl enable --now "$s" >/dev/null 2>&1 || { rep+="✘ $s: no arranco\n"; todo=1; continue; }
        fi
        rep+="✔ $s: activo\n"
    done
    SERVICIOS_TXT=$rep
    return $todo
}

red_local() {
    local cidr
    cidr=$(ip -o -f inet addr show scope global 2>/dev/null | awk '{print $4; exit}')
    if [[ -n $cidr ]]; then
        awk -F'[./]' '{ m=$5; ip=($1*16777216)+($2*65536)+($3*256)+$4; n=int(ip/2^(32-m))*2^(32-m);
            printf "%d.%d.%d.%d/%d\n", int(n/16777216)%256, int(n/65536)%256, int(n/256)%256, n%256, m }' <<<"$cidr"
    else echo "192.168.1.0/24"; fi
}

elegir_interfaz() {
    local items=() i principal
    principal=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1); exit}')
    for i in /sys/class/net/*; do
        i=${i##*/}; [[ $i == lo ]] && continue
        grep -qE 'up|unknown' "/sys/class/net/$i/operstate" 2>/dev/null || continue
        if [[ $i == "$principal" ]]; then items=("$i" "Interfaz principal (sale a la red)" "${items[@]}")
        else items+=("$i" "Interfaz encendida"); fi
    done
    (( ${#items[@]} )) || items=(lo "Loopback")
    menu "Interfaz de red" "Selecciona la interfaz:" "${items[@]}"
}

archivo_mon() { mkdir -p "$DIR_MONITOREO"; echo "$DIR_MONITOREO/${1}_$(date +%Y%m%d_%H%M%S).$2"; }

archivo_listo() {
    [[ -s $1 ]] || { msg "Error" "No se genero el archivo."; return; }
    registrar "ARCHIVO de monitoreo $1"
    if [[ $1 == *.pcap* ]]; then
        msg "Archivo guardado" "\Z2✔ Resultado guardado en:\Zn\n$1 ($(tam "$(stat -c%s "$1")"))\n\nPara verlo:  wireshark $1   o   tshark -r $1"
    else
        msg "Archivo guardado" "\Z2✔ Resultado guardado en:\Zn\n$1 ($(tam "$(stat -c%s "$1")"))\n\nPara verlo desde la terminal:  cat $1"
    fi
}

# -- Panel en vivo: lee /proc cada segundo y dibuja barras ----------------------
barra() {   # barra porcentaje
    local p=$1 ancho=40 n col b r
    n=$(( p * ancho / 100 )); (( n > ancho )) && n=$ancho
    if (( p < 60 )); then col=$VERDE; elif (( p < 85 )); then col=$AMARILLO; else col=$ROJO; fi
    b=$(printf '%*s' "$n" ''); r=$(printf '%*s' $((ancho-n)) '')
    printf "%s%s%s%s%s %3d%%" "$col" "${b// /█}" "$GRIS" "${r// /░}" "$RESET" "$p"
}

panel_en_vivo() {
    local c idle1 idle2 tot1 tot2 cpu memt mema ram disco tecla iface rx1 tx1 rx2 tx2 hist="" chis
    leer_cpu() { local _ u n s i w q sq st; read -r _ u n s i w q sq st _ < /proc/stat; echo "$((i+w)) $((u+n+s+i+w+q+sq+st))"; }
    read -r idle1 tot1 <<<"$(leer_cpu)"
    declare -A rxa txa
    while read -r iface rx1 tx1; do rxa[$iface]=$rx1; txa[$iface]=$tx1; done < <(awk 'NR>2 {sub(/:/, " "); print $1, $2, $10}' /proc/net/dev)
    local salir=0
    trap 'salir=1' INT                      # Ctrl+C tambien sale del panel
    tput civis; clear
    while (( ! salir )); do
        # espera hasta 1 segundo una tecla: q = salir
        if read -rsn1 -t 1 tecla && [[ $tecla == [qQ] ]]; then break; fi
        (( salir )) && break
        read -r idle2 tot2 <<<"$(leer_cpu)"
        cpu=$(( (tot2-tot1) > 0 ? 100 - (idle2-idle1)*100/(tot2-tot1) : 0 )); idle1=$idle2; tot1=$tot2
        memt=$(awk '/MemTotal/ {print $2}' /proc/meminfo); mema=$(awk '/MemAvailable/ {print $2}' /proc/meminfo)
        ram=$(( (memt-mema)*100/memt ))
        disco=$(df --output=pcent / | tail -n 1 | tr -dc '0-9')
        hist="$hist $cpu"; hist=$(awk '{for(i=(NF>50?NF-49:1);i<=NF;i++) printf "%s ", $i}' <<<"$hist")
        chis=$(for v in $hist; do c=$(( v * 7 / 100 )); printf '%s' "${BLOQUES[c]}"; done)
        tput cup 0 0
        printf "%s╔══════════════════════════════  %s · MONITOR EN VIVO  ══════════════════════════════╗%s\n" "$NARANJA" "$EMPRESA" "$RESET"
        printf "   %s%s%s   ·   actualiza cada segundo   ·   presiona %sq%s o Ctrl+C para salir\033[K\n\n" "$GRIS" "$(date '+%d/%m/%Y %H:%M:%S')" "$RESET" "$NEGRITA" "$RESET"
        printf "   %sCPU       %s %s\033[K\n" "$NEGRITA" "$RESET" "$(barra "$cpu")"
        printf "             %s%s%s\033[K\n" "$AZUL" "$chis" "$RESET"
        printf "   %sRAM       %s %s   %s de %s\033[K\n" "$NEGRITA" "$RESET" "$(barra "$ram")" "$(tam $(( (memt-mema)*1024 )))" "$(tam $((memt*1024)))"
        printf "   %sDisco /   %s %s\033[K\n" "$NEGRITA" "$RESET" "$(barra "${disco:-0}")"
        printf "   %sCarga     %s %s   (%s nucleos)\033[K\n\n" "$NEGRITA" "$RESET" "$(cut -d' ' -f1-3 /proc/loadavg)" "$(nproc)"
        printf "   %s%-12s %14s %14s%s\033[K\n" "$NARANJA" "INTERFAZ" "⬇ RECIBE" "⬆ ENVIA" "$RESET"
        while read -r iface rx2 tx2; do
            [[ $iface == lo ]] && continue
            printf "   %-12s %12s/s %12s/s\033[K\n" "$iface" "$(tam $(( rx2 - ${rxa[$iface]:-$rx2} )))" "$(tam $(( tx2 - ${txa[$iface]:-$tx2} )))"
            rxa[$iface]=$rx2; txa[$iface]=$tx2
        done < <(awk 'NR>2 {sub(/:/, " "); print $1, $2, $10}' /proc/net/dev)
        printf "\n   %s%-8s %-10s %6s %6s  %s%s\033[K\n" "$NARANJA" PID USUARIO %CPU %MEM PROCESO "$RESET"
        ps -eo pid=,user=,pcpu=,pmem=,comm= --sort=-pcpu | head -n 8 | awk '{printf "   %-8s %-10s %6s %6s  %s\033[K\n", $1, $2, $3, $4, $5}'
        tput ed
    done
    trap ':' INT
    tput cnorm; clear
}
BLOQUES=(▁ ▂ ▃ ▄ ▅ ▆ ▇ █)

# -- Herramientas de monitoreo --------------------------------------------------
mon_nmap() {
    local objetivo tipo opciones arch=""
    existe nmap || { msg "Error" "nmap no esta instalado (dnf install nmap)."; return; }
    objetivo=$(entrada "Nmap" "Objetivo (IP, rango o red):" "$(red_local)") || return
    tipo=$(menu "Nmap" "Tipo de escaneo:" \
        equipos   "Descubrir equipos conectados en la red (-sn)" \
        puertos   "Puertos mas comunes (-F)" \
        servicios "Servicios y versiones (-sV)" \
        sistema   "Detectar sistema operativo (-O)" \
        completo  "Escaneo completo y agresivo (-A)") || return
    case $tipo in
        equipos)   opciones=(-sn) ;;
        puertos)   opciones=(-F) ;;
        servicios) opciones=(-sV --top-ports 200) ;;
        sistema)   opciones=(-O --osscan-guess) ;;
        completo)  opciones=(-A -T4) ;;
    esac
    if sino "Nmap" "¿Guardar el resultado en un archivo?"; then
        arch=$(entrada "Nmap" "Ruta del archivo:" "$(archivo_mon nmap txt)") || return
        mkdir -p "$(dirname "$arch")"; opciones+=(-oN "$arch")
    fi
    registrar "NMAP ${opciones[*]} $objetivo"
    en_vivo "Nmap" nmap "${opciones[@]}" "$objetivo"
    [[ -n $arch ]] && archivo_listo "$arch"
}

mon_iftop() {
    local iface modo seg arch
    existe iftop || { msg "Error" "iftop no esta instalado (dnf install epel-release && dnf install iftop)."; return; }
    iface=$(elegir_interfaz) || return
    modo=$(menu "iftop" "¿Como quieres usar iftop?" \
        vivo    "En vivo, pantalla completa (interactivo)" \
        archivo "Medir N segundos y guardar en archivo (modo texto)") || return
    if [[ $modo == vivo ]]; then
        msg "iftop" "Teclas utiles dentro de iftop:\n\n  \Z3q\Zn  salir\n  \Z3n\Zn  mostrar IP / nombres\n  \Z3p\Zn  mostrar puertos\n  \Z3t\Zn  cambiar modo de vista"
        clear; registrar "IFTOP en vivo $iface"; iftop -i "$iface" -P; return
    fi
    seg=$(pedir_validado "iftop" "¿Cuantos segundos medir?" 10 '^[0-9]+$' "Escribe un numero.") || return
    arch=$(entrada "iftop" "Ruta del archivo:" "$(archivo_mon "iftop_$iface" txt)") || return
    mkdir -p "$(dirname "$arch")"
    info_box "iftop" "Midiendo trafico en $iface durante $seg segundos...\n\n\Z3\$ iftop -i $iface -t -s $seg -P -n -N\Zn"
    { echo "$EMPRESA - Trafico de red con iftop"
      echo "Interfaz: $iface  Duracion: $seg s  Fecha: $(date '+%F %T')"; echo
      iftop -i "$iface" -t -s "$seg" -P -n -N 2>&1; } > "$arch"
    registrar "IFTOP $iface $seg s -> $arch"
    ver_archivo "$arch" "$arch"
    archivo_listo "$arch"
}

mon_wireshark() {
    local grafico=0 items=() modo iface seg arch
    existe wireshark && hay_escritorio && grafico=1
    (( grafico )) || existe tshark || { msg "Error" "Wireshark no esta instalado (dnf install wireshark wireshark-cli)."; return; }
    (( grafico )) && items+=(vivo "Abrir Wireshark capturando en vivo (ventana)")
    items+=(pcap "Capturar N segundos y guardar en archivo .pcap" abrir "Abrir un archivo .pcap guardado")
    (( grafico )) || items+=(tshark "Ver paquetes en vivo en la terminal (tshark)")
    modo=$(menu "Wireshark" "¿Que quieres hacer?" "${items[@]}") || return
    if [[ $modo == abrir ]]; then
        arch=$(elegir_archivo_guardado '\.pcapn?g?$') || return
        if (( grafico )); then lanzar_wireshark -r "$arch"; msg "Wireshark" "\Z2✔ Wireshark abierto con\Zn $arch"
        else tshark -r "$arch" 2>/dev/null | head -n 200 > "$TMP/pk.txt"; ver_archivo "Paquetes de $arch" "$TMP/pk.txt"; fi
        return
    fi
    iface=$(elegir_interfaz) || return
    case $modo in
        vivo)
            lanzar_wireshark -i "$iface" -k
            registrar "WIRESHARK en $iface"
            msg "Wireshark" "\Z2✔ Wireshark abierto capturando en $iface\Zn (revisa la ventana del escritorio).\n\nFiltros utiles: dns · icmp · tcp · tls · http\nPara guardar: boton rojo (detener) -> File -> Save As" ;;
        tshark)
            clear; registrar "TSHARK en $iface"; tshark -i "$iface" -c 2000 ;;
        pcap)
            seg=$(pedir_validado "Wireshark" "¿Cuantos segundos capturar?" 15 '^[0-9]+$' "Escribe un numero.") || return
            arch=$(entrada "Wireshark" "Ruta del archivo:" "$(archivo_mon "captura_$iface" pcap)") || return
            mkdir -p "$(dirname "$arch")"; chmod 755 "$(dirname "$arch")"
            msg "Wireshark" "Mientras captura, genera trafico\n(abre una pagina web o haz ping) para que haya paquetes."
            en_vivo "Captura con tshark ($seg s en $iface)" tshark -i "$iface" -a "duration:$seg" -w "$arch"
            [[ -s $arch ]] || { msg "Error" "No se pudo capturar (¿esta instalado wireshark-cli?)."; return; }
            chmod 644 "$arch"; registrar "TSHARK captura $iface $seg s -> $arch"
            tshark -r "$arch" -q -z io,phs 2>/dev/null > "$TMP/phs.txt"
            ver_archivo "Resumen por protocolo  (tshark -r archivo -q -z io,phs)" "$TMP/phs.txt"
            archivo_listo "$arch"
            (( grafico )) && sino "Wireshark" "¿Abrir la captura en Wireshark?" && lanzar_wireshark -r "$arch" ;;
    esac
}

mon_reporte() {
    local arch red
    arch=$(entrada "Reporte" "¿Donde guardar el reporte?" "$(archivo_mon reporte txt)") || return
    mkdir -p "$(dirname "$arch")"
    red=$(red_local)
    info_box "Reporte" "Generando reporte del servidor...\n(puede tardar unos segundos)"
    seccion() { printf '-- %s %s\n' "$1" "$(printf '%.0s-' $(seq 1 $((60 - ${#1}))))"; }
    {
        echo "======================================================================"
        echo "  $EMPRESA - REPORTE DE MONITOREO DEL SERVIDOR"
        echo "  Fecha: $(date '+%F %T')"
        echo "======================================================================"; echo
        seccion "Equipo y tiempo encendido";            hostname; uptime; echo
        seccion "Memoria RAM";                          free -h; echo
        seccion "Espacio en disco";                     df -h -x tmpfs -x devtmpfs; echo
        seccion "Interfaces de red";                    ip -br addr; echo
        seccion "Puertos abiertos (servicios escuchando)"; ss -tuln; echo
        seccion "Procesos que mas CPU consumen";       ps -eo pid,user,pcpu,pmem,comm --sort=-pcpu | head -n 11; echo
        seccion "Usuarios conectados";                  who; echo
        if existe nmap; then seccion "Equipos encontrados en la red (nmap -sn $red)"; nmap -sn -T4 "$red"; echo; fi
        seccion "Servicios"
        for s in crond atd sshd httpd nagios mariadb snmpd firewalld; do
            printf "  %-10s %s\n" "$s" "$(systemctl is-active "$s" 2>/dev/null)"
        done
    } > "$arch" 2>&1
    registrar "REPORTE -> $arch"
    ver_archivo "$arch" "$arch"
    archivo_listo "$arch"
}

elegir_archivo_guardado() {   # $1 = expresion regular opcional para filtrar
    local items=() f
    [[ -d $DIR_MONITOREO ]] || { msg "Archivos" "Todavia no hay archivos en $DIR_MONITOREO"; return 1; }
    while read -r f; do
        [[ -n $f ]] && items+=("$f" "$(tam "$(stat -c%s "$DIR_MONITOREO/$f")")  $(date -r "$DIR_MONITOREO/$f" '+%d/%m %H:%M')")
    done < <(ls -1t "$DIR_MONITOREO" | grep -E "${1:-.}")
    (( ${#items[@]} )) || { msg "Archivos" "No hay archivos guardados en $DIR_MONITOREO"; return 1; }
    f=$(menu "Archivos de monitoreo" "Selecciona el archivo:" "${items[@]}") || return 1
    echo "$DIR_MONITOREO/$f"
}

mon_archivos() {
    local arch
    arch=$(elegir_archivo_guardado) || return
    if [[ $arch == *.pcap* ]]; then
        if existe wireshark && hay_escritorio && sino "Archivo" "¿Abrir en Wireshark?"; then
            lanzar_wireshark -r "$arch"; msg "Wireshark" "\Z2✔ Wireshark abierto.\Zn"
        else
            tshark -r "$arch" 2>/dev/null | head -n 200 > "$TMP/pk.txt"; ver_archivo "Paquetes de $arch" "$TMP/pk.txt"
        fi
    else
        ver_archivo "$arch" "$arch"
    fi
}

# -- Nagios --------------------------------------------------------------------
permisos_web_nagios() {   # Apache debe leer el archivo de contraseñas y la configuracion
    [[ -f /etc/nagios/passwd ]] && { chown root:apache /etc/nagios/passwd; chmod 640 /etc/nagios/passwd; }
    usermod -aG nagios apache 2>/dev/null
    systemctl enable --now php-fpm >/dev/null 2>&1
}

reparar_nagios() {   # corrige las causas comunes por las que nagios.service no arranca
    local rep="" c d errores
    info_box "Reparando Nagios" "Corrigiendo permisos de Nagios..."
    # 1) el usuario nagios debe poder leer su configuracion
    chgrp -R nagios /etc/nagios; chmod -R g+rX /etc/nagios
    rep+="✔ Permisos de lectura de /etc/nagios corregidos\n"
    # 2) carpetas donde Nagios escribe
    for c in /var/spool/nagios /var/log/nagios /var/lib/nagios /var/cache/nagios /var/run/nagios /run/nagios; do
        [[ -d $c ]] && { chown -R nagios:nagios "$c"; chmod -R u+rwX,g+rX "$c"; }
    done
    mkdir -p /var/spool/nagios/checkresults /var/log/nagios/archives /var/run/nagios /var/spool/nagios/cmd
    chown nagios:nagios /var/spool/nagios/checkresults /var/log/nagios/archives /var/run/nagios
    chown nagios:apache /var/spool/nagios/cmd; chmod 2775 /var/spool/nagios/cmd
    echo "d /run/nagios 0775 nagios nagios -" > /etc/tmpfiles.d/nagios-nova.conf
    rep+="✔ Carpetas de trabajo de Nagios corregidas\n"
    # 3) SELinux: solo Nagios en modo permisivo
    restorecon -R /etc/nagios /var/spool/nagios /var/log/nagios /var/run/nagios 2>/dev/null
    if [[ $(getenforce 2>/dev/null) == Enforcing ]]; then
        info_box "Reparando Nagios" "Configurando SELinux para Nagios...\n(la primera vez tarda 1-3 minutos)"
        setsebool -P httpd_can_network_connect on 2>/dev/null
        existe semanage || dnf install -y policycoreutils-python-utils >/dev/null 2>&1
        for d in nagios_t nagios_system_plugin_t nagios_services_plugin_t nagios_unconfined_plugin_t httpd_nagios_script_t; do
            semanage permissive -l 2>/dev/null | grep -qw "$d" || semanage permissive -a "$d" 2>/dev/null
        done
        rep+="✔ SELinux: Nagios en modo permisivo\n"
    fi
    # 4) revisar la configuracion
    errores=$(nagios -v /etc/nagios/nagios.cfg 2>&1 | grep -i "error" | grep -v "Total Errors: *0")
    if [[ -n $errores ]]; then
        msg "Reparando Nagios" "${rep}\n\Z1✘ La configuracion todavia tiene errores:\Zn\n$errores"; return 1
    fi
    rep+="✔ Configuracion de Nagios valida (0 errores)\n"
    # 5) arrancar
    systemctl reset-failed nagios 2>/dev/null
    if systemctl enable --now nagios >/dev/null 2>&1; then
        msg "Reparando Nagios" "${rep}\n\Z2✔ Nagios arranco correctamente.\Zn"; return 0
    fi
    if [[ $(getenforce 2>/dev/null) == Enforcing ]] && sino "Nagios" "Sigue sin arrancar.\n¿Poner SELinux en modo permisivo temporal (hasta reiniciar) y reintentar?"; then
        setenforce 0; systemctl reset-failed nagios
        systemctl start nagios && { msg "Nagios" "\Z2✔ Nagios arranco (SELinux permisivo hasta el proximo reinicio).\Zn"; return 0; }
    fi
    journalctl -u nagios -n 25 --no-pager > "$TMP/nagios.txt" 2>&1
    ver_archivo "Nagios no arranco — ultimos mensajes (journalctl -u nagios)" "$TMP/nagios.txt"
    return 1
}

mon_nagios() {
    existe nagios || { msg "Nagios" "Nagios no esta instalado.\nEjecuta: sudo bash instalar_servidor.sh nagios"; return; }
    info_box "Nagios" "Iniciando servicios httpd y nagios..."
    if ! asegurar_servicios httpd nagios; then reparar_nagios || return; fi
    permisos_web_nagios; systemctl restart httpd
    registrar "NAGIOS abierto"
    abrir_navegador "http://localhost/nagios"
    msg "Nagios Core" "Nagios vigila servicios y equipos de la red (HTTP, SSH, carga, disco, ping...)\ny muestra alertas en una pagina web.\n\n\Z2✔ httpd y nagios activos\Zn — abriendo \Z3http://localhost/nagios\Zn\n\nUsuario: \Z3nagiosadmin\Zn    Contraseña: \Z3nova2026\Zn"
}

mon_cacti() {
    if [[ ! -f /usr/share/cacti/poller.php && ! -f /var/www/html/cacti/poller.php ]]; then
        msg "Cacti" "Cacti no esta instalado.\nEjecuta: sudo bash instalar_servidor.sh cacti"; return
    fi
    info_box "Cacti" "Iniciando servicios mariadb, snmpd, php-fpm y httpd..."
    if asegurar_servicios mariadb snmpd php-fpm httpd; then
        registrar "CACTI abierto"
        abrir_navegador "http://localhost/cacti"
        msg "Cacti" "Cacti genera graficas historicas (trafico de red, CPU, memoria) via SNMP.\n\n${SERVICIOS_TXT}\nAbriendo \Z3http://localhost/cacti\Zn\n\nUsuario: \Z3admin\Zn    Contraseña: \Z3Nova2026!\Zn  (primer acceso: admin / admin)"
    else
        msg "Cacti" "${SERVICIOS_TXT}\nAlgun servicio no arranco. Ejecuta: sudo bash instalar_servidor.sh cacti"
    fi
}

mon_servicios() {
    local s d a e inactivos=() sel
    {
        printf "%-11s %-24s %-14s %s\n" SERVICIO DESCRIPCION ESTADO "AL ARRANCAR"
        printf '%.0s-' {1..70}; echo
        while read -r s d; do
            a=$(systemctl is-active "$s" 2>/dev/null); e=$(systemctl is-enabled "$s" 2>/dev/null)
            printf "%-11s %-24s %-14s %s\n" "$s" "$d" "$([[ $a == active ]] && echo "● activo" || echo "○ ${a:-no instalado}")" "${e:--}"
        done <<'EOF'
crond Tareas cron
atd Tareas at
sshd Acceso remoto SSH
httpd Servidor web Apache
nagios Nagios
mariadb Base de datos (Cacti)
snmpd SNMP (Cacti)
firewalld Firewall
EOF
    } > "$TMP/serv.txt"
    ver_archivo "Estado de los servicios   (systemctl is-active / is-enabled)" "$TMP/serv.txt"
    for s in crond atd sshd httpd nagios mariadb snmpd firewalld; do
        systemctl is-active --quiet "$s" || inactivos+=("$s" "" off)
    done
    (( ${#inactivos[@]} )) || return
    sino "Servicios" "¿Iniciar algun servicio detenido?" || return
    sel=$(casillas "Servicios" "¿Cuales?" "${inactivos[@]}") || return
    [[ -z $sel ]] && return
    # shellcheck disable=SC2046
    asegurar_servicios $(echo "$sel")
    msg "Servicios" "$SERVICIOS_TXT"
}

# ═════════════════════════════════════════════════════════════════════════════
#  MENUS
# ═════════════════════════════════════════════════════════════════════════════
menu_usuarios() {
    local op
    while op=$(menu "Gestion > Usuarios" "Colaboradores con acceso al servidor de planta" \
        1 "Alta de usuario" 2 "Baja de usuario" 3 "Modificar usuario" 4 "Consulta de usuarios"); do
        case $op in 1) usuario_alta ;; 2) usuario_baja ;; 3) usuario_modificar ;; 4) usuario_consulta ;; esac
    done
}

menu_grupos() {
    local op
    while op=$(menu "Gestion > Grupos" "Cada departamento de la armadora es un grupo" \
        1 "Alta de grupo" 2 "Baja de grupo" 3 "Modificar grupo" 4 "Consulta de grupos"); do
        case $op in 1) grupo_alta ;; 2) grupo_baja ;; 3) grupo_modificar ;; 4) grupo_consulta ;; esac
    done
}

menu_procesos() {
    local op
    while op=$(menu "Gestion > Procesos" "Procesos en ejecucion" 1 "Por usuario activo" 2 "Del sistema"); do
        case $op in 1) procesos_usuario ;; 2) procesos_sistema ;; esac
    done
}

menu_gestion() {
    local op
    while op=$(menu "Actividades de gestion" "Usuarios, grupos y procesos del servidor" \
        1 "Usuarios" 2 "Grupos (departamentos)" 3 "Procesos" 4 "Inicializar estructura de la planta (demo)"); do
        case $op in 1) menu_usuarios ;; 2) menu_grupos ;; 3) menu_procesos ;; 4) inicializar_planta ;; esac
    done
}

menu_tareas() {
    local op
    while op=$(menu "Automatizacion de tareas" "Cron = tareas repetitivas · At = tareas de una sola vez" \
        1 "Cron · Listar tareas" 2 "Cron · Programar tarea" 3 "Cron · Poner titulo a una tarea" \
        4 "Cron · Instalar 2 tareas de ejemplo" 5 "At · Listar tareas" 6 "At · Programar tarea"); do
        case $op in 1) cron_listar ;; 2) cron_programar ;; 3) cron_titulo ;; 4) cron_ejemplos ;; 5) at_listar ;; 6) at_programar ;; esac
    done
}

menu_respaldo() {
    local op
    while op=$(menu "Respaldo de la informacion" "Protege la informacion de produccion de la planta" \
        1 "tar + gzip     (.tar.gz)" 2 "tar + bzip2    (.tar.bz2)" 3 "rsync          (sincronizacion)" \
        4 "dump / restore (sistema completo a USB)" 5 "Ver respaldos existentes"); do
        case $op in 1) respaldo_tar gz ;; 2) respaldo_tar bz2 ;; 3) respaldo_rsync ;; 4) respaldo_dump ;; 5) listar_respaldos ;; esac
    done
}

menu_seguridad() {
    local op
    while op=$(menu "Seguridad > Monitoreo" "Monitoreo en tiempo real de la red y el servidor" \
        1 "Panel en vivo del servidor" \
        2 "Nmap      · escaneo de red y puertos" \
        3 "iftop     · trafico de red en tiempo real" \
        4 "Wireshark · captura de paquetes" \
        5 "Nagios    · monitoreo de servicios (web)" \
        6 "Cacti     · graficas de rendimiento (web)" \
        7 "Estado de servicios" \
        8 "Generar reporte de monitoreo (archivo)" \
        9 "Ver archivos de monitoreo guardados"); do
        case $op in
            1) panel_en_vivo ;; 2) mon_nmap ;; 3) mon_iftop ;; 4) mon_wireshark ;; 5) mon_nagios ;;
            6) mon_cacti ;; 7) mon_servicios ;; 8) mon_reporte ;; 9) mon_archivos ;;
        esac
    done
}

principal() {
    if [[ $EUID -ne 0 ]]; then
        echo "${ROJO}🔒 Esta consola necesita permisos de administrador.${RESET}"
        echo "   Ejecutala asi:  ${NEGRITA}sudo bash nova_admin.sh${RESET}"
        exit 1
    fi
    existe dialog || { echo "Falta 'dialog'. Instalalo con:  sudo dnf install -y dialog"; exit 1; }
    crear_tema
    banner
    verificar_dependencias
    sleep 2
    datos_sistema
    BACKTITLE="$EMPRESA · Consola de Administracion · $HOST · $IP · $DISTRO"
    local op
    while true; do
        op=$(D --title " MENU PRINCIPAL " --cancel-label "Salir" --ok-label "Elegir" --menu \
            "\Z3$LEMA\Zn\n\nUsa las flechas y Enter. \Z4Regresar/Esc = volver al menu anterior.\Zn" 15 80 4 \
            1 "Actividades de gestion       Usuarios · Grupos · Procesos" \
            2 "Automatizacion de tareas     Cron · At" \
            3 "Respaldo de la informacion   tar-gzip · tar-bzip2 · rsync · dump" \
            4 "Seguridad y monitoreo        Nmap · iftop · Wireshark · Nagios · Cacti") || break
        case $op in 1) menu_gestion ;; 2) menu_tareas ;; 3) menu_respaldo ;; 4) menu_seguridad ;; esac
    done
    clear
    echo "${AZUL}$EMPRESA${RESET} · ¡Hasta luego! 🚗"
}

# Solo arranca el menu si el archivo se ejecuta (no si se carga con "source")
[[ ${BASH_SOURCE[0]} == "$0" ]] && principal "$@"
