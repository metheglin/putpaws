_putpaws() {
  local -a lines plain params
  local line word desc
  lines=("${(@f)$(__putpaws_candidates "$PREFIX" "${(@)words[2,CURRENT-1]}")}")
  for line in "${lines[@]}"; do
    [[ -n $line ]] || continue
    word=${line%%$'\t'*}
    desc=${line#*$'\t'}
    [[ $desc == $line ]] && desc=
    # _describe takes "word:description"; a colon in the word is escaped.
    if [[ $word == *= ]]; then
      params+=("${word//:/\\:}:$desc")
    else
      plain+=("${word//:/\\:}:$desc")
    fi
  done
  local ret=1
  (( $#plain )) && _describe -t putpaws 'putpaws' plain && ret=0
  (( $#params )) && _describe -t parameters 'parameter' params -S '' && ret=0
  return ret
}

# `bundle exec putpaws ...`, and an alias to it: zsh completes the line with
# the alias expanded, so its first word is `bundle`. Hand it to _putpaws.
_putpaws_bundle() {
  if (( CURRENT > 3 )) && [[ $words[2] == exec && ${words[3]:t} == putpaws ]]; then
    shift 2 words
    (( CURRENT -= 2 ))
    _putpaws
  else
    _default
  fi
}

# Loaded from a file in $fpath (autoload via #compdef), or sourced after
# compinit (`putpaws completion install`, or eval).
if [ "$funcstack[1]" = "_putpaws" ]; then
  _putpaws "$@"
elif (( $+functions[compdef] )); then
  compdef _putpaws putpaws
  # Take `bundle` only when nothing else completes it.
  (( $+_comps[bundle] )) || compdef _putpaws_bundle bundle
fi
