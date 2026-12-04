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

# Loaded from a file in $fpath (autoload via #compdef), or with eval.
if [ "$funcstack[1]" = "_putpaws" ]; then
  _putpaws "$@"
else
  compdef _putpaws putpaws
fi
