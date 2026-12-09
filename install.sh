#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST_DIR="$SCRIPT_DIR/dist"
BIN_SRC="$DIST_DIR/vergo"
AUTOCOMPLETE_DIR="$SCRIPT_DIR/autocomplete"

if [ ! -f "$BIN_SRC" ]; then
  echo "error: '$BIN_SRC' not found. Build it first with 'just make'." >&2
  exit 1
fi

path_contains() {
  case ":$PATH:" in
    *":$1:"*) return 0 ;;
    *) return 1 ;;
  esac
}

append_line_if_missing() {
  local file="$1"
  local match="$2"
  local line="$3"
  mkdir -p "$(dirname "$file")"
  touch "$file"
  if grep -Fq "$match" "$file"; then
    return 1
  fi
  printf '\n%s\n' "$line" >> "$file"
  return 0
}

SHELL_NAME=""
if [ -n "${SHELL:-}" ]; then
  SHELL_NAME="$(basename "$SHELL")"
fi

if path_contains "$HOME/bin"; then
  mkdir -p "$HOME/bin"
  cp "$BIN_SRC" "$HOME/bin/vergo"
  chmod +x "$HOME/bin/vergo"
  echo "Installed vergo binary to $HOME/bin/vergo"
elif path_contains "$HOME/.bin"; then
  mkdir -p "$HOME/.bin"
  cp "$BIN_SRC" "$HOME/.bin/vergo"
  chmod +x "$HOME/.bin/vergo"
  echo "Installed vergo binary to $HOME/.bin/vergo"
else
  RC_FILE=""
  PATH_LINE="export PATH=\"$DIST_DIR:\$PATH\""
  case "$SHELL_NAME" in
    zsh)
      RC_FILE="$HOME/.zshrc"
      ;;
    bash)
      if [ -f "$HOME/.bash_profile" ] && [ ! -f "$HOME/.bashrc" ]; then
        RC_FILE="$HOME/.bash_profile"
      else
        RC_FILE="$HOME/.bashrc"
      fi
      ;;
    sh|dash|ksh)
      RC_FILE="$HOME/.profile"
      ;;
    fish)
      RC_FILE="$HOME/.config/fish/config.fish"
      PATH_LINE="set -gx PATH \"$DIST_DIR\" \$PATH"
      ;;
    *)
      RC_FILE=""
      ;;
  esac

  if [ -n "$RC_FILE" ]; then
    if append_line_if_missing "$RC_FILE" "$DIST_DIR" "$PATH_LINE"; then
      echo "Added $DIST_DIR to PATH in $RC_FILE"
    else
      echo "$DIST_DIR is already configured in $RC_FILE"
    fi
  else
    echo "Could not detect a supported shell/rc file (SHELL='${SHELL:-unset}') to add $DIST_DIR to PATH." >&2
    echo "Please add it manually, e.g.: export PATH=\"$DIST_DIR:\$PATH\"" >&2
  fi
fi

case "$SHELL_NAME" in
  zsh)
    ZSH_COMP_DIR="$HOME/.zsh/completions"
    mkdir -p "$ZSH_COMP_DIR"
    cp "$AUTOCOMPLETE_DIR/_vergo" "$ZSH_COMP_DIR/_vergo"
    echo "Installed zsh completion to $ZSH_COMP_DIR/_vergo"
    ZSH_RC="$HOME/.zshrc"
    if append_line_if_missing "$ZSH_RC" '.zsh/completions' 'fpath=("$HOME/.zsh/completions" $fpath)'; then
      echo "Added $ZSH_COMP_DIR to fpath in $ZSH_RC (run 'autoload -Uz compinit && compinit' if not already enabled)"
    fi
    ;;
  bash)
    BASH_COMP_DIR="$HOME/.local/share/bash-completion/completions"
    mkdir -p "$BASH_COMP_DIR"
    cp "$AUTOCOMPLETE_DIR/vergo.bash" "$BASH_COMP_DIR/vergo"
    echo "Installed bash completion to $BASH_COMP_DIR/vergo"
    echo "If bash-completion is not active, source $BASH_COMP_DIR/vergo from your bash rc file."
    ;;
  *)
    echo "Automatic autocomplete installation is not supported for shell '${SHELL_NAME:-unknown}'."
    echo "Autocomplete scripts are available in $AUTOCOMPLETE_DIR"
    ;;
esac
