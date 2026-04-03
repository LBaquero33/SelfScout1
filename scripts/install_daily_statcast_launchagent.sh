#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENT_DIR="${HOME}/Library/LaunchAgents"
PLIST_PATH="${AGENT_DIR}/com.selfscout.baseball.statcast.daily.plist"
LOG_DIR="${APP_DIR}/logs"
RUNNER="${APP_DIR}/scripts/run_daily_statcast_refresh.sh"
HELPER_DIR="${HOME}/.selfscout/bin"
HELPER_SCRIPT="${HELPER_DIR}/run_daily_statcast_refresh_terminal.sh"
STDOUT_LOG="${LOG_DIR}/daily_statcast_refresh.log"
STDERR_LOG="${LOG_DIR}/daily_statcast_refresh.err.log"
SCHEDULE_HOUR="${SELFSCOUT_DAILY_REFRESH_HOUR:-5}"
SCHEDULE_MINUTE="${SELFSCOUT_DAILY_REFRESH_MINUTE:-10}"
ROLLING_SEASONS="${SELFSCOUT_PYBASEBALL_ROLLING_SEASONS:-4}"
USE_TERMINAL_SETTING="${SELFSCOUT_DAILY_REFRESH_USE_TERMINAL:-auto}"

if ! [[ "${SCHEDULE_HOUR}" =~ ^[0-9]+$ ]] || [[ "${SCHEDULE_HOUR}" -gt 23 ]]; then
  SCHEDULE_HOUR=5
fi
if ! [[ "${SCHEDULE_MINUTE}" =~ ^[0-9]+$ ]] || [[ "${SCHEDULE_MINUTE}" -gt 59 ]]; then
  SCHEDULE_MINUTE=10
fi
if ! [[ "${ROLLING_SEASONS}" =~ ^[0-9]+$ ]] || [[ "${ROLLING_SEASONS}" -lt 1 ]]; then
  ROLLING_SEASONS=4
fi

if [[ "${USE_TERMINAL_SETTING}" == "auto" ]]; then
  if [[ "${APP_DIR}" == "${HOME}/Documents/"* ]] || [[ "${APP_DIR}" == "${HOME}/Desktop/"* ]]; then
    USE_TERMINAL=1
  else
    USE_TERMINAL=0
  fi
elif [[ "${USE_TERMINAL_SETTING}" == "1" ]] || [[ "${USE_TERMINAL_SETTING}" == "true" ]] || [[ "${USE_TERMINAL_SETTING}" == "yes" ]]; then
  USE_TERMINAL=1
else
  USE_TERMINAL=0
fi

mkdir -p "${AGENT_DIR}"
mkdir -p "${LOG_DIR}"
chmod +x "${RUNNER}"
mkdir -p "${HELPER_DIR}"

cat > "${HELPER_SCRIPT}" <<EOF
#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${APP_DIR}"
STDOUT_LOG="${STDOUT_LOG}"
STDERR_LOG="${STDERR_LOG}"
export SELFSCOUT_APP_DIR="${APP_DIR}"
export SELFSCOUT_PYBASEBALL_ROLLING_SEASONS="\${SELFSCOUT_PYBASEBALL_ROLLING_SEASONS:-${ROLLING_SEASONS}}"
cd "${APP_DIR}"
{
  echo "[selfscout] launch-agent trigger: \$(date)"
  "\${APP_DIR}/scripts/run_daily_statcast_refresh.sh"
} >> "\${STDOUT_LOG}" 2>> "\${STDERR_LOG}"
EOF

chmod +x "${HELPER_SCRIPT}"

if [[ "${USE_TERMINAL}" == "1" ]]; then
  PROGRAM_ARGS=$(cat <<EOF
    <key>ProgramArguments</key>
    <array>
      <string>/usr/bin/osascript</string>
      <string>-e</string>
      <string>tell application "Terminal" to do script "/bin/bash '${HELPER_SCRIPT}'"</string>
    </array>
EOF
)
  LAUNCH_MODE="Terminal"
else
  PROGRAM_ARGS=$(cat <<EOF
    <key>ProgramArguments</key>
    <array>
      <string>/bin/bash</string>
      <string>${HELPER_SCRIPT}</string>
    </array>
EOF
)
  LAUNCH_MODE="Background"
fi

cat > "${PLIST_PATH}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
  <dict>
    <key>Label</key>
    <string>com.selfscout.baseball.statcast.daily</string>

${PROGRAM_ARGS}

    <key>RunAtLoad</key>
    <true/>
    
    <key>StartCalendarInterval</key>
    <dict>
      <key>Hour</key>
      <integer>${SCHEDULE_HOUR}</integer>
      <key>Minute</key>
      <integer>${SCHEDULE_MINUTE}</integer>
    </dict>
  </dict>
</plist>
PLIST

launchctl unload "${PLIST_PATH}" >/dev/null 2>&1 || true
launchctl load "${PLIST_PATH}"

echo "Installed launch agent:"
echo "  ${PLIST_PATH}"
echo "Daily schedule:"
echo "  $(printf '%02d:%02d' "${SCHEDULE_HOUR}" "${SCHEDULE_MINUTE}") local time"
echo "Rolling seasons:"
echo "  ${ROLLING_SEASONS}"
echo "Launch mode:"
echo "  ${LAUNCH_MODE}"
echo "Logs:"
echo "  ${STDOUT_LOG}"
echo "  ${STDERR_LOG}"
