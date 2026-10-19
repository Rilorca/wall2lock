#!/usr/bin/env bash
set -e

# Configurable paths with environment overrides for flexibility and unit testing
GDM_WALLPAPER="${GDM_WALLPAPER:-/usr/share/backgrounds/waywallen_lock.jpg}"
SDDM_WALLPAPER="${SDDM_WALLPAPER:-/usr/share/sddm/waywallen_lock.jpg}"
USER_WALLPAPER="${USER_WALLPAPER:-$HOME/.local/share/waywallen/current_lock.jpg}"
# Auto-detect Waywallen config & DB (native or Flatpak)
if [[ -z "${CONFIG_PATH:-}" ]]; then
    FLATPAK_CONFIG="$HOME/.var/app/org.waywallen.waywallen/config/waywallen/config.toml"
    NATIVE_CONFIG="$HOME/.config/waywallen/config.toml"
    if pgrep -f "org.waywallen.waywallen" >/dev/null 2>&1 && [[ -f "$FLATPAK_CONFIG" ]]; then
        CONFIG_PATH="$FLATPAK_CONFIG"
    elif [[ -f "$FLATPAK_CONFIG" && -f "$NATIVE_CONFIG" ]]; then
        if [[ "$FLATPAK_CONFIG" -nt "$NATIVE_CONFIG" ]]; then
            CONFIG_PATH="$FLATPAK_CONFIG"
        else
            CONFIG_PATH="$NATIVE_CONFIG"
        fi
    elif [[ -f "$FLATPAK_CONFIG" ]]; then
        CONFIG_PATH="$FLATPAK_CONFIG"
    else
        CONFIG_PATH="$NATIVE_CONFIG"
    fi
fi

if [[ -z "${DB_PATH:-}" ]]; then
    FLATPAK_DB="$HOME/.var/app/org.waywallen.waywallen/data/waywallen/waywallen-v2.db"
    NATIVE_DB="$HOME/.local/share/waywallen/waywallen-v2.db"
    if [[ "$CONFIG_PATH" == *".var/app/org.waywallen.waywallen"* ]] && [[ -f "$FLATPAK_DB" ]]; then
        DB_PATH="$FLATPAK_DB"
    elif [[ -f "$FLATPAK_DB" && -f "$NATIVE_DB" ]]; then
        if [[ "$FLATPAK_DB" -nt "$NATIVE_DB" ]]; then
            DB_PATH="$FLATPAK_DB"
        else
            DB_PATH="$NATIVE_DB"
        fi
    elif [[ -f "$FLATPAK_DB" ]]; then
        DB_PATH="$FLATPAK_DB"
    else
        DB_PATH="$NATIVE_DB"
    fi
fi

# Ensure DBus session bus address is available (crucial for systemd --user services at boot)
if [[ -z "$DBUS_SESSION_BUS_ADDRESS" ]]; then
    USER_ID=$(id -u)
    if [[ -S "/run/user/$USER_ID/bus" ]]; then
        export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$USER_ID/bus"
    fi
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "$EXTRACTOR" ]]; then
    if [[ -f "$SCRIPT_DIR/wall2lock_extractor.py" ]]; then
        EXTRACTOR="$SCRIPT_DIR/wall2lock_extractor.py"
    elif [[ -f "$HOME/.local/bin/wall2lock_extractor.py" ]]; then
        EXTRACTOR="$HOME/.local/bin/wall2lock_extractor.py"
    else
        EXTRACTOR="$SCRIPT_DIR/waywallen_extractor.py"
    fi
fi
MONITORS_XML="${MONITORS_XML:-$HOME/.config/monitors.xml}"

# Check if skwd-wall is running or configured in KDE Plasma
IS_SKWD=0
if [[ "${FORCE_ENGINE:-}" == "skwd" ]]; then
    IS_SKWD=1
elif [[ "${FORCE_ENGINE:-}" == "waywallen" ]]; then
    IS_SKWD=0
elif [[ -n "${CONFIG_PATH:-}" && "$CONFIG_PATH" != "$HOME/.config/waywallen/config.toml" && "$CONFIG_PATH" != "$HOME/.var/app/org.waywallen.waywallen/config/waywallen/config.toml" ]]; then
    # Caller explicitly targeted a specific Waywallen config (e.g. in tests)
    IS_SKWD=0
elif [[ -f "$CONFIG_PATH" ]]; then
    if pgrep -x waywallen >/dev/null 2>&1 || pgrep -f "org.waywallen.waywallen" >/dev/null 2>&1 || systemctl --user is-active --quiet waywallen 2>/dev/null; then
        IS_SKWD=0
    elif command -v skwd-helm >/dev/null 2>&1 && pgrep -x skwd-walld >/dev/null 2>&1; then
        IS_SKWD=1
    elif grep -q "org.skwd.wall.plasma" "$HOME/.config/kscreenlockerrc" 2>/dev/null; then
        IS_SKWD=1
    fi
else
    # Default config.toml does not exist: check if skwd is active
    if command -v skwd-helm >/dev/null 2>&1 && pgrep -x skwd-walld >/dev/null 2>&1; then
        IS_SKWD=1
    elif grep -q "org.skwd.wall.plasma" "$HOME/.config/kscreenlockerrc" 2>/dev/null; then
        IS_SKWD=1
    elif [[ -f "$HOME/.config/skwd-wall-v2/config.json" ]]; then
        IS_SKWD=1
    fi
fi

if [[ "$IS_SKWD" -eq 1 ]]; then
    echo "Detected skwd-wall / Plasma environment"
    USER_DIR="$(dirname "$USER_WALLPAPER")"
    mkdir -p "$USER_DIR"

    if [[ -f "$EXTRACTOR" ]] && command -v python3 >/dev/null 2>&1; then
        SKWD_ARGS=(--source skwd --user-out "$USER_WALLPAPER")
        if [[ -n "$SDDM_WALLPAPER" ]]; then
            SKWD_ARGS+=(--sddm-out "$SDDM_WALLPAPER")
        fi
        if [[ -n "$GDM_WALLPAPER" && -w "$GDM_WALLPAPER" ]]; then
            SKWD_ARGS+=(--gdm-out "$GDM_WALLPAPER")
        fi

        if python3 "$EXTRACTOR" "${SKWD_ARGS[@]}"; then
            echo "Lock screen and SDDM wallpaper synced from skwd: $USER_WALLPAPER"

            # Update GNOME background and screensaver if on GNOME
            if command -v gsettings >/dev/null 2>&1; then
                gsettings set org.gnome.desktop.background picture-uri "file://$USER_WALLPAPER" 2>/dev/null || true
                gsettings set org.gnome.desktop.background picture-uri-dark "file://$USER_WALLPAPER" 2>/dev/null || true
                gsettings set org.gnome.desktop.screensaver picture-uri "file://$USER_WALLPAPER" 2>/dev/null || true
            fi

            # Update KDE Lockscreen if available
            if command -v kwriteconfig6 >/dev/null 2>&1; then
                CURRENT_PLUGIN=""
                if command -v kreadconfig6 >/dev/null 2>&1; then
                    CURRENT_PLUGIN=$(kreadconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin 2>/dev/null || echo "")
                fi
                # When skwd is used, ensure the live plasma wallpaper plugin is active
                if [[ -d "/usr/share/plasma/wallpapers/org.skwd.wall.plasma" ]] || [[ "$CURRENT_PLUGIN" == "org.skwd.wall.plasma" ]]; then
                    kwriteconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin org.skwd.wall.plasma 2>/dev/null || true
                fi
                kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key Image "$USER_WALLPAPER" 2>/dev/null || true
                kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key PreviewImage "$USER_WALLPAPER" 2>/dev/null || true
            fi

            exit 0
        fi
    fi
fi

# Extract current wallpaper ID from config.toml
if [[ ! -f "$CONFIG_PATH" ]]; then
    echo "Config not found: $CONFIG_PATH"
    exit 1
fi

# 1. First attempt: global last_wallpaper
WALLPAPER_ID=$(awk -F '=' '/^\[global\]/ { in_global=1; next } /^\[/ { in_global=0 } in_global && $1 ~ /^\s*last_wallpaper\s*$/ { gsub(/["[:space:]]/, "", $2); print $2; exit }' "$CONFIG_PATH")

# 2. Fallback: look for display-specific wallpaper that is not empty, not 0, not none
if [[ -z "$WALLPAPER_ID" || "$WALLPAPER_ID" == "0" || "$WALLPAPER_ID" == "none" ]]; then
    WALLPAPER_ID=$(awk -F '=' '/^\s*last_wallpaper\s*=/ { gsub(/["[:space:]]/, "", $2); if ($2 != "" && $2 != "0" && $2 != "none") { print $2 } }' "$CONFIG_PATH" | head -n 1)
fi

if [[ -z "$WALLPAPER_ID" ]]; then
    echo "Could not determine current wallpaper ID"
    exit 1
fi

# Query database for item info
if [[ ! -f "$DB_PATH" ]]; then
    echo "Database not found: $DB_PATH"
    exit 1
fi

QUERY="SELECT item.type, library.path, item.path, item.preview_path FROM item JOIN library ON item.library_id = library.id WHERE item.id = $WALLPAPER_ID;"
RESULT=$(sqlite3 -noheader -list -separator '|' "$DB_PATH" "$QUERY" 2>/dev/null || true)

if [[ -z "$RESULT" ]]; then
    echo "No item found in DB for ID $WALLPAPER_ID"
    exit 1
fi

IFS='|' read -r TYPE LIB_PATH ITEM_PATH PREVIEW_PATH <<< "$RESULT"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ ! -f "$EXTRACTOR" ]]; then
    if [[ -f "$SCRIPT_DIR/wall2lock_extractor.py" ]]; then
        EXTRACTOR="$SCRIPT_DIR/wall2lock_extractor.py"
    elif [[ -f "$HOME/.local/bin/wall2lock_extractor.py" ]]; then
        EXTRACTOR="$HOME/.local/bin/wall2lock_extractor.py"
    else
        EXTRACTOR="$SCRIPT_DIR/waywallen_extractor.py"
    fi
fi
MONITORS_XML="${MONITORS_XML:-$HOME/.config/monitors.xml}"

# High-resolution multi-monitor extraction using wall2lock_extractor.py
if [[ -f "$EXTRACTOR" ]] && command -v python3 >/dev/null 2>&1; then
    python3 "$EXTRACTOR" \
        --type "$TYPE" \
        --lib "$LIB_PATH" \
        --item "$ITEM_PATH" \
        --preview "$PREVIEW_PATH" \
        --user-out "$USER_WALLPAPER" \
        --gdm-out "$GDM_WALLPAPER" \
        --sddm-out "$SDDM_WALLPAPER" \
        --monitors "$MONITORS_XML"
else
    # Fallback extraction logic
    resolve_path() {
        local base="$1"
        local rel="$2"
        if [[ "$rel" = /* ]]; then
            echo "$rel"
        else
            echo "$base/$rel"
        fi
    }

    USER_DIR="$(dirname "$USER_WALLPAPER")"
    mkdir -p "$USER_DIR"
    TARGET_TEMP="${USER_DIR}/.extract_tmp_$$.jpg"
    SOURCE_IMG=""

    trap 'rm -f "$TARGET_TEMP" 2>/dev/null || true' EXIT

    if [[ "$TYPE" == "video" ]]; then
        FULL_VIDEO=$(resolve_path "$LIB_PATH" "$ITEM_PATH")
        if [[ -f "$FULL_VIDEO" ]]; then
            ffmpeg -y -ss 00:00:01 -i "$FULL_VIDEO" -vframes 1 -q:v 2 "$TARGET_TEMP" 2>/dev/null || \
            ffmpeg -y -i "$FULL_VIDEO" -vframes 1 -q:v 2 "$TARGET_TEMP" 2>/dev/null || true
            if [[ -s "$TARGET_TEMP" ]]; then
                SOURCE_IMG="$TARGET_TEMP"
            fi
        fi
    fi

    if [[ -z "$SOURCE_IMG" ]]; then
        ITEM_FULL=$(resolve_path "$LIB_PATH" "$ITEM_PATH")
        if [[ -f "$ITEM_FULL" ]]; then
            SOURCE_IMG="$ITEM_FULL"
        fi
    fi

    if [[ -z "$SOURCE_IMG" && -n "$PREVIEW_PATH" && "$PREVIEW_PATH" != "NULL" ]]; then
        PREV_FULL=$(resolve_path "$LIB_PATH" "$PREVIEW_PATH")
        if [[ -f "$PREV_FULL" ]]; then
            SOURCE_IMG="$PREV_FULL"
        fi
    fi

    if [[ -z "$SOURCE_IMG" || ! -f "$SOURCE_IMG" ]]; then
        echo "Could not find image source for wallpaper"
        exit 1
    fi

    if [[ "$SOURCE_IMG" != "$TARGET_TEMP" ]]; then
        ffmpeg -y -i "$SOURCE_IMG" -vframes 1 -q:v 2 "$TARGET_TEMP" 2>/dev/null || cp -f "$SOURCE_IMG" "$TARGET_TEMP"
    fi

    mv -f "$TARGET_TEMP" "$USER_WALLPAPER"
    chmod 644 "$USER_WALLPAPER" 2>/dev/null || true

    if [[ -w "$GDM_WALLPAPER" ]]; then
        cp -f "$USER_WALLPAPER" "$GDM_WALLPAPER" 2>/dev/null || cat "$USER_WALLPAPER" > "$GDM_WALLPAPER" 2>/dev/null || true
        chmod 644 "$GDM_WALLPAPER" 2>/dev/null || true
    fi

    if [[ -w "$SDDM_WALLPAPER" ]]; then
        cp -f "$USER_WALLPAPER" "$SDDM_WALLPAPER" 2>/dev/null || cat "$USER_WALLPAPER" > "$SDDM_WALLPAPER" 2>/dev/null || true
        chmod 644 "$SDDM_WALLPAPER" 2>/dev/null || true
    fi
fi

# Update GNOME background and screensaver
if command -v gsettings >/dev/null 2>&1; then
    gsettings set org.gnome.desktop.background picture-uri "file://$USER_WALLPAPER" 2>/dev/null || true
    gsettings set org.gnome.desktop.background picture-uri-dark "file://$USER_WALLPAPER" 2>/dev/null || true
    gsettings set org.gnome.desktop.screensaver picture-uri "file://$USER_WALLPAPER" 2>/dev/null || true
fi

# Update KDE Lockscreen if available
if command -v kwriteconfig6 >/dev/null 2>&1; then
    CURRENT_PLUGIN=""
    if command -v kreadconfig6 >/dev/null 2>&1; then
        CURRENT_PLUGIN=$(kreadconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin 2>/dev/null || echo "")
    fi
    if [[ "$CURRENT_PLUGIN" != "org.skwd.wall.plasma" ]]; then
        kwriteconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin org.kde.image 2>/dev/null || true
    fi
    kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key Image "$USER_WALLPAPER" 2>/dev/null || true
    kwriteconfig6 --file kscreenlockerrc --group Greeter --group Wallpaper --group org.kde.image --group General --key PreviewImage "$USER_WALLPAPER" 2>/dev/null || true
fi

echo "Lock screen and desktop wallpaper updated successfully to: $USER_WALLPAPER"
