#!/usr/bin/env bash
set -euo pipefail

# rollback-to-sddm.sh: Restores SDDM (Plasma) as the default display manager

info() { echo -e "\033[0;34m[INFO]\033[0m $*"; }
success() { echo -e "\033[0;32m[OK]\033[0m $*"; }
error() { echo -e "\033[0;31m[ERROR]\033[0m $*" >&2; }

if [[ $EUID -ne 0 ]]; then
    error "Este script debe ejecutarse con permisos de superusuario:"
    error "  sudo $0"
    exit 1
fi

info "Restableciendo SDDM como gestor de inicio..."
systemctl disable gdm.service 2>/dev/null || true
systemctl enable sddm.service

if [[ -f /usr/lib/systemd/system/sddm.service ]]; then
    ln -sf /usr/lib/systemd/system/sddm.service /etc/systemd/system/display-manager.service
fi

success "¡SDDM restaurado exitosamente como pantalla de inicio!"
