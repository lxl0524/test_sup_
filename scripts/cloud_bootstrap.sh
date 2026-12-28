#!/usr/bin/env bash
# 云端沙箱可配置脚本（预制模板，内容可随意改）
#
# 用法：
#   填到「设置脚本（首次运行）」：RUN_MODE=setup   bash cloud_bootstrap.sh
#   填到「启动脚本（每次运行）」：RUN_MODE=startup bash cloud_bootstrap.sh
#   不指定 RUN_MODE 时自动判断：首次运行做初始化，之后只做启动
#
# 配置优先级：环境变量 > 配置文件 > 内置默认值
# 配置文件路径：CONFIG_FILE，默认读取脚本同目录下的 cloud_bootstrap.env

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${CONFIG_FILE:-$SCRIPT_DIR/cloud_bootstrap.env}"

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

# 只解析 KEY=VALUE 形式的行；已存在的环境变量不会被覆盖
load_config() {
  [[ -f "$CONFIG_FILE" ]] || return 0
  local line key value
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    if [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      value="${BASH_REMATCH[2]}"
      value="${value#"${value%%[![:space:]]*}"}"
      value="${value%"${value##*[![:space:]]}"}"
      if [[ ${#value} -ge 2 && ( ( "${value:0:1}" == '"' && "${value: -1}" == '"' ) || ( "${value:0:1}" == "'" && "${value: -1}" == "'" ) ) ]]; then
        value="${value:1:${#value}-2}"
      fi
      [[ -n "${!key+x}" ]] && continue
      declare -g "$key=$value"
    else
      log "忽略无法解析的配置行：$line"
    fi
  done < "$CONFIG_FILE"
}

set_defaults() {
  : "${RUN_MODE:=auto}"          # setup | startup | auto
  : "${STATE_DIR:=/tmp/qoder-cloud}"
  : "${WORKSPACE_DIR:=$HOME/workspace}"
  : "${CLONE_DEPTH:=1}"
  : "${APT_PACKAGES:=}"
  : "${PIP_PACKAGES:=}"
  : "${NPM_PACKAGES:=}"
  : "${GIT_USER_NAME:=}"
  : "${GIT_USER_EMAIL:=}"
  : "${REPOS:=}"
  : "${START_CMD:=}"
  : "${DRY_RUN:=0}"
}

run() {
  if [[ "$DRY_RUN" == "1" ]]; then
    log "DRY_RUN 跳过：$*"
  else
    "$@"
  fi
}

do_setup() {
  log "开始初始化（首次运行）"

  local sudo_cmd=""
  if [[ "$(id -u)" != "0" ]] && command -v sudo >/dev/null 2>&1; then
    sudo_cmd="sudo"
  fi

  if [[ -n "$APT_PACKAGES" ]]; then
    # 包列表按空格拆分是有意为之
    # shellcheck disable=SC2086
    run $sudo_cmd apt-get update
    # shellcheck disable=SC2086
    run $sudo_cmd apt-get install -y $APT_PACKAGES
  fi

  if [[ -n "$PIP_PACKAGES" ]]; then
    # shellcheck disable=SC2086
    run python3 -m pip install $PIP_PACKAGES
  fi

  if [[ -n "$NPM_PACKAGES" ]]; then
    # shellcheck disable=SC2086
    run npm install -g $NPM_PACKAGES
  fi

  if [[ -n "$GIT_USER_NAME" ]]; then
    run git config --global user.name "$GIT_USER_NAME"
  fi
  if [[ -n "$GIT_USER_EMAIL" ]]; then
    run git config --global user.email "$GIT_USER_EMAIL"
  fi

  if [[ -n "$REPOS" ]]; then
    run mkdir -p "$WORKSPACE_DIR"
    for repo in $REPOS; do
      local dest="$WORKSPACE_DIR/${repo##*/}"
      if [[ -d "$dest/.git" ]]; then
        log "已存在，跳过克隆：$dest"
        continue
      fi
      if command -v gh >/dev/null 2>&1; then
        run gh repo clone "$repo" "$dest" -- --depth "$CLONE_DEPTH"
      else
        run git clone --depth "$CLONE_DEPTH" "https://github.com/$repo" "$dest"
      fi
    done
  fi

  if command -v gh >/dev/null 2>&1; then
    if gh auth status >/dev/null 2>&1; then
      log "gh 已登录"
    else
      log "gh 未登录，跳过"
    fi
  fi

  run mkdir -p "$STATE_DIR"
  if [[ "$DRY_RUN" == "1" ]]; then
    log "DRY_RUN 跳过写入初始化标记：$MARKER"
  else
    : > "$MARKER"
    log "初始化完成，标记文件：$MARKER"
  fi
}

do_startup() {
  log "启动（每次运行）"
  log "当前时间：$(date '+%F %T %Z')  工作目录：$(pwd)"

  local tool
  for tool in git gh python3 node; do
    if command -v "$tool" >/dev/null 2>&1; then
      log "$tool：$("$tool" --version 2>&1 | head -n 1 || true)"
    fi
  done

  if [[ -n "$START_CMD" ]]; then
    log "执行 START_CMD：$START_CMD"
    run bash -lc "$START_CMD"
  else
    log "未配置 START_CMD，仅打印环境信息"
  fi
}

main() {
  load_config
  set_defaults
  MARKER="$STATE_DIR/setup.done"

  log "RUN_MODE=$RUN_MODE  CONFIG_FILE=$CONFIG_FILE  STATE_DIR=$STATE_DIR"

  case "$RUN_MODE" in
    setup)
      do_setup
      ;;
    startup)
      do_startup
      ;;
    auto)
      if [[ -f "$MARKER" ]]; then
        log "检测到初始化标记，跳过初始化"
      else
        do_setup
      fi
      do_startup
      ;;
    *)
      log "未知 RUN_MODE：$RUN_MODE（可选 setup | startup | auto）"
      exit 1
      ;;
  esac
}

main "$@"
