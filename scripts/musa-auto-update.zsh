#!/bin/zsh

# Build and install MUSA only after a successful compile and signature check.
# The LaunchAgent runs this for both GitHub polling and local source changes.

set -u

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SUPPORT="$HOME/Library/Application Support/Musa"
UPDATER_STATE="$SUPPORT/updater"
LOG="$UPDATER_STATE/update.log"
LOCK="$UPDATER_STATE/update.lock"
FINGERPRINT_FILE="$UPDATER_STATE/last-built-fingerprint"
DESTINATION="$HOME/Applications/MUSA.app"

mkdir -p "$UPDATER_STATE" "$HOME/Applications"
touch "$LOG"
exec >>"$LOG" 2>&1

if ! mkdir "$LOCK" 2>/dev/null; then
    exit 0
fi

STAGING_ROOT=""
cleanup() {
    [[ -n "$STAGING_ROOT" && -d "$STAGING_ROOT" ]] && rm -rf "$STAGING_ROOT"
    rmdir "$LOCK" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

log() {
    print -r -- "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

cd "$ROOT" || exit 1
log "Checking MUSA source at $ROOT"

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    if git fetch --quiet origin main; then
        if [[ -z "$(git status --porcelain --untracked-files=normal)" ]]; then
            LOCAL_COMMIT="$(git rev-parse HEAD)"
            REMOTE_COMMIT="$(git rev-parse origin/main)"
            if [[ "$LOCAL_COMMIT" != "$REMOTE_COMMIT" ]]; then
                if git merge --ff-only origin/main; then
                    log "Updated source to $(git rev-parse --short HEAD)"
                else
                    log "Remote update was not fast-forward; keeping the current source"
                    exit 1
                fi
            fi
        else
            log "Local source edits detected; building them without pulling over them"
        fi
    else
        log "GitHub could not be reached; checking the current local source"
    fi
fi

FINGERPRINT="$({
    find Package.swift Sources Resources scripts -type f -exec shasum -a 256 {} \; 2>/dev/null
} | sort | shasum -a 256 | awk '{print $1}')"

if [[ -f "$FINGERPRINT_FILE" ]] && [[ "$(<"$FINGERPRINT_FILE")" == "$FINGERPRINT" ]] && [[ -x "$DESTINATION/Contents/MacOS/MUSA" ]]; then
    log "No source changes"
    exit 0
fi

export CLANG_MODULE_CACHE_PATH="$ROOT/.cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.cache/swiftpm"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFTPM_MODULECACHE_OVERRIDE"

log "Building MUSA"
if ! swift build -c release; then
    log "Build failed; the installed MUSA app was not changed"
    exit 1
fi

STAGING_ROOT="$(mktemp -d "$UPDATER_STATE/stage.XXXXXX")"
STAGED_APP="$STAGING_ROOT/MUSA.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
ditto "$ROOT/.build/release/Musa" "$STAGED_APP/Contents/MacOS/MUSA"
ditto "$ROOT/Resources/Info.plist" "$STAGED_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable MUSA" "$STAGED_APP/Contents/Info.plist"

if [[ -d "$ROOT/.build/release/Musa_Musa.bundle" ]]; then
    ditto "$ROOT/.build/release/Musa_Musa.bundle" "$STAGED_APP/Contents/Resources/Musa_Musa.bundle"
fi
if [[ -f "$ROOT/Resources/MusaLogo.png" ]]; then
    ditto "$ROOT/Resources/MusaLogo.png" "$STAGED_APP/Contents/Resources/MusaLogo.png"
fi

SIGNING_IDENTITY="${MUSA_SIGNING_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development:/ {print $2; exit}')}"
if [[ -z "$SIGNING_IDENTITY" ]]; then
    log "No stable Apple Development signing identity was found; keeping the installed app"
    exit 1
fi

log "Signing with $SIGNING_IDENTITY"
codesign --force --deep --sign "$SIGNING_IDENTITY" "$STAGED_APP"
codesign --verify --deep --strict "$STAGED_APP"

pkill -x MUSA 2>/dev/null || true
ditto "$STAGED_APP" "$DESTINATION"
print -r -- "$FINGERPRINT" >| "$FINGERPRINT_FILE"
open "$DESTINATION"
log "Installed and opened MUSA at source revision $(git rev-parse --short HEAD 2>/dev/null || print local)"

