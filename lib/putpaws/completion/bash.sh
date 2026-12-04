_putpaws() {
  # Work on the line itself rather than COMP_WORDS, which bash splits at
  # `:` and `=` (so `ecs:run` and `launch=app` would become several words).
  local line=${COMP_LINE:0:COMP_POINT}
  local cur=
  case $line in
    *[[:space:]]) ;;
    *) cur=${line##*[[:space:]]} ;;
  esac
  local -a done_words
  read -r -a done_words <<< "${line%"$cur"}"

  # Readline replaces only the part of the word after the last word break
  # (`:` or `=`), so that part is what each candidate has to supply.
  local wb= i c
  for (( i=${#cur}-1; i>=0; i-- )); do
    c=${cur:i:1}
    case $COMP_WORDBREAKS in
      *"$c"*) wb=${cur:0:i+1}; break ;;
    esac
  done

  local -a lines=()
  while IFS= read -r line; do
    lines+=("$line")
  done < <(__putpaws_candidates "$cur" "${done_words[@]:1}")
  local word
  COMPREPLY=()
  for line in "${lines[@]}"; do
    word=${line%%$'\t'*}
    [[ $word == "$cur"* ]] || continue
    # complete -o nospace: add the space here except after `name=`.
    case $word in
      *=) ;;
      *) word="$word " ;;
    esac
    COMPREPLY+=("${word#"$wb"}")
  done
}

complete -o nospace -F _putpaws putpaws
