#!/bin/sh
# Install a published AppImage for the current user. No shell profile changes.
# Keep all work inside the function so an interrupted pipe cannot install a
# partially received script.
install_editor() (
    set -eu
    umask 077
    app=OpenMeister40
    command_name=openmeister40
    version=1.0.0-beta.4
    x86_sha=d7a1ac41718a0ea6d33150467e04282977eb68b4f0c382e456f8830c3b8441a1
    arm_sha=91e0c1ac76a7b50f5f1e19ee0d67c3e5db3ab0df2b5304fbff711e660140d567
    icon_sha=dda06f510696d8fde7757d5ea66ca3d1bb765302f959dc3a65aa3846b89b1643
    app_id=org.openhkamp.openmeister40

    fail() { printf '%s: %s\n' "$app" "$*" >&2; exit 1; }
    case "$#:${1-}" in
        0:|1:--uninstall) ;;
        *) fail "Usage: sh install.sh [--uninstall]" ;;
    esac
    [ "$(uname -s)" = Linux ] || fail 'This installer requires Linux.'
    [ "$(id -u)" != 0 ] || fail 'Run as your normal user, without sudo.'
    case "${HOME-}" in /*) ;; *) fail 'HOME must be an absolute path.' ;; esac
    data=${XDG_DATA_HOME:-"$HOME/.local/share"}
    case "$data" in /*) ;; *) fail 'XDG_DATA_HOME must be an absolute path.' ;; esac
    if [ "$(printf '%s' "$HOME$data" | LC_ALL=C tr -d '[:cntrl:]')" != "$HOME$data" ]; then
        fail 'Control characters in installation paths are unsupported.'
    fi

    base=$HOME/.local/opt
    dest=$base/$command_name
    bin=$HOME/.local/bin/$command_name
    menu=$data/applications/$app_id.desktop
    # Never overwrite or remove a local build, a package or someone else's link.
    check_link() {
        if [ -e "$1" ] || [ -L "$1" ]; then
            [ -L "$1" ] && [ "$(readlink "$1")" = "$2" ] ||
                fail "Another installation uses $1. Keep it or move it first."
        fi
    }
    check_link "$bin" "$dest/launch"
    check_link "$menu" "$dest/editor.desktop"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
        [ ! -L "$dest" ] && [ -f "$dest/.managed" ] &&
            [ "$(cat "$dest/.managed")" = "$app_id" ] ||
            fail "Refusing to change an unmanaged directory at $dest."
    fi
    if [ "${1-}" = --uninstall ]; then
        rm -f -- "$bin" "$menu"
        if [ -d "$dest" ]; then
            rm -f -- "$dest/launch" "$dest/editor.desktop" "$dest/icon.png" \
                "$dest/editor.AppImage" "$dest/.managed"
            rmdir -- "$dest" || printf 'Kept additional files in %s\n' "$dest"
        fi
        printf 'Removed %s. Your libraries are unchanged.\n' "$app"
        exit 0
    fi

    case "$(uname -m)" in
        x86_64|amd64) arch=x86_64; expected=$x86_sha ;;
        aarch64|arm64) arch=arm64; expected=$arm_sha ;;
        *) fail 'Supported Linux processors are x86-64 and ARM64.' ;;
    esac
    [ ! -e "/usr/bin/$command_name" ] || fail 'A system installation already exists. Update it with your package manager.'
    command -v curl >/dev/null || fail 'Install curl first.'
    command -v sha256sum >/dev/null || fail 'Install GNU coreutils first.'

    mkdir -p "$base"
    stage=$(mktemp -d "$base/.$command_name.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    trap 'exit 1' HUP INT TERM
    fetch() {
        curl -qfsSL --proto '=https' --proto-redir '=https' --retry 2 \
            --connect-timeout 15 --max-time 180 --output "$stage/$2" "$1" ||
            fail "Could not download $2."
        digest=$(sha256sum < "$stage/$2")
        [ "${digest%% *}" = "$3" ] || fail "SHA-256 mismatch for $2. Installation stopped."
    }

    printf 'Downloading %s %s for Linux %s…\n' "$app" "$version" "$arch"
    url=https://github.com/OpenHKAmps/$app/releases/download/v$version
    fetch "$url/$app-$version-Linux-$arch.AppImage" editor.AppImage "$expected"
    fetch "https://raw.githubusercontent.com/OpenHKAmps/$app/v$version/linux/desktop/$app_id.png" icon.png "$icon_sha"

    # A machine without FUSE can run the same image using its extraction mode.
    cat > "$stage/launch" <<'LAUNCH'
#!/bin/sh
image="$HOME/.local/opt/openmeister40/editor.AppImage"
if [ ! -r /dev/fuse ] || [ ! -w /dev/fuse ] ||
   ! (command -v fusermount3 || command -v fusermount) >/dev/null; then
    export APPIMAGE_EXTRACT_AND_RUN=1
fi
exec "$image" "$@"
LAUNCH

    # Desktop entries use their own escaping rules. Exec is one quoted argument.
    executable=$(printf '%s' "$bin" | sed 's/[%]/%%/g; s/["`$\\]/\\&/g; s/\\/\\\\/g')
    icon=$(printf '%s' "$dest/icon.png" | sed 's/\\/\\\\/g')
    cat > "$stage/editor.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=OpenMeister
Exec="$executable" %F
Icon=$icon
Terminal=false
Categories=AudioVideo;Audio;Midi;
DESKTOP
    chmod 755 "$stage/launch" "$stage/editor.AppImage"
    printf '%s\n' "$app_id" > "$stage/.managed"
    mkdir -p "$HOME/.local/bin" "$data/applications"
    # Prepare and verify both downloads before replacing the executable.
    if [ -d "$dest" ]; then
        for name in icon.png editor.desktop launch editor.AppImage; do
            mv -fT "$stage/$name" "$dest/$name"
        done
    else
        mv -T "$stage" "$dest"
    fi
    [ -L "$bin" ] || ln -sT "$dest/launch" "$bin"
    [ -L "$menu" ] || ln -sT "$dest/editor.desktop" "$menu"
    printf 'Installed %s %s. Find OpenMeister in Applications or run ~/.local/bin/%s.\n' "$app" "$version" "$command_name"
)

install_editor "$@"
