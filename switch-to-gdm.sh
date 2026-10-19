#!/usr/bin/env bash
set -euo pipefail

# switch-to-gdm.sh: Safe migration from SDDM (Plasma) to GDM (GNOME)
# Fixes icon permissions and themes to prevent black screen issues.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

info() { echo -e "\033[0;34m[INFO]\033[0m $*"; }
success() { echo -e "\033[0;32m[OK]\033[0m $*"; }
warn() { echo -e "\033[0;33m[AVISO]\033[0m $*"; }
error() { echo -e "\033[0;31m[ERROR]\033[0m $*" >&2; }

if [[ $EUID -ne 0 ]]; then
    error "Este script debe ejecutarse con permisos de superusuario:"
    error "  sudo $0"
    exit 1
fi

TARGET_USER="${SUDO_USER:-rodrigo}"
USER_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)

echo "=========================================================="
echo "  Wall2Lock: Activando pantalla de bloqueo / GDM de GNOME"
echo "=========================================================="

# 1. PREVENCIÓN DE PANTALLA NEGRA: Reparar Iconos de GDM
info "1. Verificando temas de iconos en GDM para evitar pantalla negra..."
GDM_DCONF_FILE="/etc/dconf/db/gdm.d/95-gdm-settings"

# Si existe configuración previa de gdm-settings
if [[ -f "$GDM_DCONF_FILE" ]]; then
    cp -f "$GDM_DCONF_FILE" "${GDM_DCONF_FILE}.bak"
    # Extraer el tema de iconos configurado
    CONFIGURED_ICON=$(grep -E "^\s*icon-theme\s*=" "$GDM_DCONF_FILE" | head -n 1 | cut -d"'" -f2 || true)
    
    if [[ -n "$CONFIGURED_ICON" ]]; then
        info "Tema de iconos configurado en GDM: '$CONFIGURED_ICON'"
        if [[ ! -d "/usr/share/icons/$CONFIGURED_ICON" ]]; then
            warn "El tema '$CONFIGURED_ICON' no existe en /usr/share/icons/ (estaba en carpeta de usuario inaccesible para GDM)."
            
            # Buscar en el home del usuario
            if [[ -d "$USER_HOME/.local/share/icons/$CONFIGURED_ICON" ]]; then
                info "Instalando '$CONFIGURED_ICON' a nivel de sistema (/usr/share/icons/)..."
                cp -rf "$USER_HOME/.local/share/icons/$CONFIGURED_ICON" /usr/share/icons/
                # Copiar también temas padre si es Papirus
                for parent_icon in Papirus Papirus-Dark Papirus-Light; do
                    if [[ -d "$USER_HOME/.local/share/icons/$parent_icon" && ! -d "/usr/share/icons/$parent_icon" ]]; then
                        cp -rf "$USER_HOME/.local/share/icons/$parent_icon" /usr/share/icons/
                    fi
                done
                chmod -R 755 /usr/share/icons/Papirus* 2>/dev/null || true
                success "Iconos instalados a nivel de sistema con permisos 755."
            else
                warn "No se encontraron los iconos en carpeta de usuario. Restableciendo icon-theme='Adwaita' por seguridad."
                sed -i "s/icon-theme=.*/icon-theme='Adwaita'/" "$GDM_DCONF_FILE"
            fi
        fi
    fi
fi

# Actualizar base de datos dconf de GDM
if command -v dconf >/dev/null 2>&1; then
    dconf update
    success "Base de datos de configuración dconf actualizada."
fi

# 2. Configurar wallpaper dinámico en el tema de GDM
info "2. Configurando wallpaper sincronizado de Wall2Lock en GDM..."
export TARGET_USER
bash "$SCRIPT_DIR/setup-gdm-theme.sh"

# Asegurar permisos del archivo de imagen
GDM_WALLPAPER="/usr/share/backgrounds/waywallen_lock.jpg"
mkdir -p "$(dirname "$GDM_WALLPAPER")"
touch "$GDM_WALLPAPER"
chown "$TARGET_USER:$TARGET_USER" "$GDM_WALLPAPER" 2>/dev/null || true
chmod 644 "$GDM_WALLPAPER"

# Sincronizar configuración de monitores hacia GDM para evitar desfases de resolución
if [[ -f "$USER_HOME/.config/monitors.xml" ]]; then
    info "Sincronizando configuración de pantallas hacia GDM (/var/lib/gdm/.config/monitors.xml)..."
    mkdir -p /var/lib/gdm/.config /etc/xdg
    cp -f "$USER_HOME/.config/monitors.xml" /var/lib/gdm/.config/monitors.xml
    cp -f "$USER_HOME/.config/monitors.xml" /etc/xdg/monitors.xml
    chmod 644 /var/lib/gdm/.config/monitors.xml /etc/xdg/monitors.xml
    success "Configuración de monitores sincronizada en GDM."
fi

# 3. Cambiar Display Manager de SDDM a GDM en systemd
info "3. Configurando GDM como el gestor de inicio predeterminado..."
systemctl disable sddm.service 2>/dev/null || true
systemctl enable gdm.service

# Crear enlace seguro si systemctl no lo creó
if [[ -f /usr/lib/systemd/system/gdm.service ]]; then
    ln -sf /usr/lib/systemd/system/gdm.service /etc/systemd/system/display-manager.service
fi

success "¡GDM activado con éxito como pantalla de bloqueo e inicio!"
echo ""
echo "Resumen de protecciones aplicadas:"
echo "  [✓] Iconos del sistema accesibles para el usuario del greeter (evita pantalla negra)."
echo "  [✓] Tema GNOME Shell recompilado con el fondo de Wall2Lock."
echo "  [✓] Permisos de escritura asignados a $TARGET_USER en $GDM_WALLPAPER."
echo "  [✓] SDDM desactivado y GDM activado en systemd."
echo ""
echo "Nota: El cambio surtirá efecto la próxima vez que reinicies o cierres sesión."
echo "Si deseas volver a SDDM en cualquier momento, ejecuta: sudo ./rollback-to-sddm.sh"
