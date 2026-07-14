#!/bin/zsh

# Install a per-user LaunchAgent that watches local MUSA source and polls GitHub.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="com.musa.voice.updater"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
STATE="$HOME/Library/Application Support/Musa/updater"
SOURCE="$HOME/Library/Application Support/Musa/source"
REPOSITORY="$(git -C "$ROOT" remote get-url origin 2>/dev/null || print 'https://github.com/Uthmangunu/Voiceex.git')"
TEMP_PLIST="$STATE/$LABEL.plist"

mkdir -p "$HOME/Library/LaunchAgents" "$STATE"
if [[ ! -d "$SOURCE/.git" ]]; then
    git clone --branch main --single-branch "$REPOSITORY" "$SOURCE"
else
    git -C "$SOURCE" fetch origin main
    git -C "$SOURCE" switch main
    git -C "$SOURCE" merge --ff-only origin/main
fi
UPDATER="$SOURCE/scripts/musa-auto-update.zsh"
chmod +x "$UPDATER"
plutil -create xml1 "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :Label string $LABEL" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :ProgramArguments array" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :ProgramArguments:0 string /bin/zsh" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :ProgramArguments:1 string $UPDATER" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :WorkingDirectory string $SOURCE" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :RunAtLoad bool true" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :StartInterval integer 60" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :ThrottleInterval integer 10" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :ProcessType string Background" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :WatchPaths array" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :WatchPaths:0 string $SOURCE/Package.swift" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :WatchPaths:1 string $SOURCE/Sources" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :WatchPaths:2 string $SOURCE/Resources" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :WatchPaths:3 string $SOURCE/scripts" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :StandardOutPath string $STATE/launchd.log" "$TEMP_PLIST"
/usr/libexec/PlistBuddy -c "Add :StandardErrorPath string $STATE/launchd.log" "$TEMP_PLIST"
plutil -lint "$TEMP_PLIST"
ditto "$TEMP_PLIST" "$PLIST"

launchctl bootout "gui/$UID/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$UID" "$PLIST"
launchctl enable "gui/$UID/$LABEL"
launchctl kickstart -k "gui/$UID/$LABEL"

print "MUSA automatic updates are enabled."
print "Source mirror: $SOURCE"
print "Log: $STATE/update.log"
