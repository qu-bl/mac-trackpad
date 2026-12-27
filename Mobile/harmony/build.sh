#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ -f ../../Scripts/version.py ]]; then python3 ../../Scripts/version.py --check; fi
if [ -n "${COMMANDLINE_TOOL_DIR:-}" ]; then
  export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$COMMANDLINE_TOOL_DIR/sdk}"
  export JAVA_HOME="${JAVA_HOME:-$COMMANDLINE_TOOL_DIR/jdk/Contents/Home}"
  if ! [ -x "$JAVA_HOME/bin/java" ]; then
    if [ -x "$COMMANDLINE_TOOL_DIR/jdk/bin/java" ]; then
      export JAVA_HOME="$COMMANDLINE_TOOL_DIR/jdk"
    else
      unset JAVA_HOME
    fi
  fi
  export PATH="$COMMANDLINE_TOOL_DIR/ohpm/bin:$COMMANDLINE_TOOL_DIR/hvigor/bin:$COMMANDLINE_TOOL_DIR/node/bin:$PATH"
elif [ -z "${DEVECO_HOME:-}" ]; then
  for app in "/Applications/DevEco-Studio.app" "/Applications/DevEco Studio.app" "$HOME/Applications/DevEco-Studio.app"; do
    if [ -d "$app/Contents/tools" ]; then DEVECO_HOME="$app/Contents"; break; fi
  done
fi
if [ -n "${DEVECO_HOME:-}" ]; then
  export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$DEVECO_HOME/sdk}"
  export JAVA_HOME="${JAVA_HOME:-$DEVECO_HOME/jbr/Contents/Home}"
  export PATH="$DEVECO_HOME/tools/ohpm/bin:$DEVECO_HOME/tools/hvigor/bin:$DEVECO_HOME/tools/node/bin:$JAVA_HOME/bin:$PATH"
fi
if ! command -v ohpm >/dev/null || ! command -v hvigorw >/dev/null; then
  echo '未找到 ohpm 或 hvigorw。请使用 DevEco Studio 自带的工具，或设置 DEVECO_HOME 到对应的 Contents 目录。' >&2
  exit 2
fi
python3 sync.py
ohpm install
hvigorw --mode module -p module=entry@default -p product=default -p buildMode=debug assembleHap --no-daemon
find entry/build -type f -name '*.hap' -print
