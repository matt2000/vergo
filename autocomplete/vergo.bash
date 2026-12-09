# bash completion for vergo

_vergo_completions() {
  local cur prev commands
  COMPREPLY=()
  cur="${COMP_WORDS[COMP_CWORD]}"
  prev=""
  if [ "$COMP_CWORD" -ge 1 ]; then
    prev="${COMP_WORDS[COMP_CWORD-1]}"
  fi

  commands="up update verify tag commit ci install hooks release help -h --help -v --version"

  if [ "$COMP_CWORD" -eq 1 ]; then
    COMPREPLY=( $(compgen -W "$commands" -- "$cur") )
    return 0
  fi

  case "$prev" in
    install|hooks)
      COMPREPLY=( $(compgen -W "-f --force" -- "$cur") )
      return 0
      ;;
  esac
}

complete -F _vergo_completions vergo
