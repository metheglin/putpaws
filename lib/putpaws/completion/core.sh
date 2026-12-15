# Completion candidates for `putpaws`, shared by the zsh and bash scripts.
# Written in plain sh so that both shells run the same logic.
#
#   __putpaws_candidates <word being completed> <completed words after `putpaws`>...
#
# Prints one candidate per line as "word<TAB>description". A word ending in
# `=` is a parameter name: the shell adds no space after it. A parameter of a
# script (run:<name>) has a third field, "script", so that zsh can show them
# apart from the parameters every script takes.
# Everything is read from .putpaws/ of the current directory. JSON keys are
# read with ruby; nothing else starts a process, so a Tab stays quick.

__putpaws_candidates() {
  [ -n "${ZSH_VERSION-}" ] && emulate -L sh
  local cur env task last w
  # Split words the usual way whatever IFS the caller has.
  local IFS
  IFS=$(printf ' \t\n_')
  IFS=${IFS%_}
  cur=$1
  shift
  env=
  task=
  last=
  for w in "$@"; do
    last=$w
    case $w in
      -*|*=*) ;;
      *)
        if [ -z "$env" ] && [ -z "$task" ] && __putpaws_is_env "$w"; then
          env=$w
        elif [ -z "$task" ]; then
          task=$w
        fi
        ;;
    esac
  done

  case $cur in
    *=*)
      case $task in
        run:?*) __putpaws_script_values "$env" "${task#run:}" "${cur%%=*}" ;;
      esac
      __putpaws_values "$env" "${cur%%=*}"
      return 0
      ;;
  esac

  if [ -z "$task" ]; then
    if [ -z "$env" ]; then
      __putpaws_envs
      __putpaws_global_tasks
    else
      __putpaws_env_tasks
      __putpaws_scripts "$env"
    fi
    return 0
  fi

  if [ "$task" = completion ]; then
    case $last in
      completion)
        printf '%s\t%s\n' \
          install 'Set up Tab completion' \
          uninstall 'Undo what install did' \
          status 'Show what is installed' \
          zsh 'Print the zsh script' \
          bash 'Print the bash script'
        ;;
      install) printf 'zsh\tzsh\nbash\tbash\n' ;;
    esac
    return 0
  fi

  case $task in
    run:?*) __putpaws_script_params "$env" "${task#run:}" "$@" ;;
  esac
  __putpaws_params "$task" "$@"
  return 0
}

__putpaws_root() {
  printf '%s' .putpaws
}

__putpaws_is_env() {
  [ "$1" != provisioning ] && [ -f "$(__putpaws_root)/$1/application.json" ]
}

# Environments: folders under .putpaws/ that hold application.json.
__putpaws_envs() {
  local dir name
  for dir in "$(__putpaws_root)"/*/; do
    name=${dir%/}
    name=${name##*/}
    __putpaws_is_env "$name" && printf '%s\tenvironment\n' "$name"
  done
  return 0
}

# Tasks that do not take an environment.
__putpaws_global_tasks() {
  printf '%s\t%s\n' \
    ready 'Interview inputs and generate provision.json + IAM role drafts' \
    steady 'Create IAM roles from the reviewed drafts' \
    ahead 'Show what `up` would do (dry-run)' \
    up 'Build infra as far as possible' \
    away 'Install the AI agent guide' \
    provision:init 'Same as ready' \
    provision:roles 'Same as steady' \
    provision:plan 'Same as ahead' \
    provision:up 'Same as up' \
    ai:install 'Same as away' \
    completion 'Print the shell completion script'
}

# Tasks that follow an environment.
__putpaws_env_tasks() {
  printf '%s\t%s\n' \
    info 'Settings, launches and schedules (no AWS access)' \
    launch:list 'List launches (no AWS access)' \
    script:list 'List scripts, started as run:<name> (no AWS access)' \
    ecs:run 'Run a command on a temporary task' \
    ecs:shell 'Start a temporary task and attach to it' \
    ecs:attach 'Attach to a running task' \
    ecs:forward 'Port forwarding through a running task' \
    ecs:deploy 'Redeploy the service' \
    log:tail 'Show logs' \
    log:tailf 'Follow logs' \
    code_build:build 'Start the CI build' \
    scheduler:list 'List schedules (no AWS access)' \
    scheduler:deploy 'Deploy a schedule to EventBridge Scheduler' \
    iam:grant 'Resolve operator managed policies'
}

__putpaws_task_params() {
  case $1 in
    ecs:run) echo 'launch target network cmd container cpu memory env ephemeral_storage task_role capacity_provider started_by group save dry wait' ;;
    ecs:shell) echo 'launch target network container cpu memory env ephemeral_storage task_role capacity_provider started_by group save dry ttl keep' ;;
    run:*) echo 'cmd container cpu memory env ephemeral_storage task_role capacity_provider started_by group dry wait yes' ;;
    ecs:attach) echo 'container' ;;
    ecs:forward) echo 'container remote local' ;;
    ecs:deploy) echo 'desired taskdef wait' ;;
    log:tail|log:tailf) echo 'since for' ;;
    code_build:build) echo 'branch tag commit_id env buildspec wait' ;;
    scheduler:deploy) echo 'schedule dry' ;;
    iam:grant) echo 'profile all' ;;
    ready|steady|ahead|up|provision:init|provision:roles|provision:plan|provision:up) echo 'service' ;;
  esac
}

__putpaws_param_description() {
  case $1 in
    launch) echo 'name in launch.json' ;;
    target) echo 'target name in infra.json' ;;
    network) echo 'network name in infra.json' ;;
    cmd) echo 'command to run' ;;
    container) echo 'container name' ;;
    cpu) echo 'task cpu units' ;;
    memory) echo 'task memory (MiB)' ;;
    env) echo "'NAME=value NAME2=value2'" ;;
    ephemeral_storage) echo 'ephemeral storage (GiB)' ;;
    task_role) echo 'task role ARN' ;;
    capacity_provider) echo 'FARGATE / FARGATE_SPOT' ;;
    started_by) echo 'startedBy of the task' ;;
    group) echo 'group of the task' ;;
    save) echo 'save the launch under this name' ;;
    dry) echo 'show only, start nothing' ;;
    wait) echo 'wait until it finishes' ;;
    ttl) echo 'time to live (Ex: 45m, 2h)' ;;
    keep) echo 'keep the task after exiting' ;;
    yes) echo 'skip the confirmation' ;;
    remote) echo 'host:port (Ex: db-host:3306)' ;;
    local) echo 'local port (Ex: :1050)' ;;
    desired) echo 'desired count' ;;
    taskdef) echo 'task definition family' ;;
    since) echo 'Ex: 2h, 1d' ;;
    for) echo 'Ex: 3h' ;;
    branch) echo 'git branch' ;;
    tag) echo 'git tag' ;;
    commit_id) echo 'git commit' ;;
    buildspec) echo 'buildspec override' ;;
    schedule) echo 'name in schedule.json' ;;
    profile) echo 'profile in operators.json' ;;
    all) echo 'all profiles' ;;
    service) echo 'service in provisioning/' ;;
  esac
}

# Parameter names of the task, leaving out those already given.
__putpaws_params() {
  local task key w given
  task=$1
  shift
  for key in $(__putpaws_task_params "$task"); do
    given=
    for w in "$@"; do
      case $w in "$key="*) given=1 ;; esac
    done
    [ -n "$given" ] || printf '%s=\t%s\n' "$key" "$(__putpaws_param_description "$key")"
  done
  return 0
}

# Values of a parameter, printed as "key=value".
__putpaws_values() {
  local env key root v
  env=$1
  key=$2
  root=$(__putpaws_root)
  case $key in
    launch) [ -n "$env" ] && __putpaws_json_keys "$root/$env/launch.json" ;;
    schedule) [ -n "$env" ] && __putpaws_json_keys "$root/$env/schedule.json" ;;
    target) __putpaws_json_keys "$root/infra.json" target ;;
    network) __putpaws_json_keys "$root/infra.json" network ;;
    profile) __putpaws_json_keys "$root/operators.json" ;;
    service) __putpaws_provisioned ;;
    capacity_provider) printf '%s\n' FARGATE FARGATE_SPOT ;;
    dry|wait|keep|all|yes) echo true ;;
    branch) git for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null ;;
    tag) git tag 2>/dev/null ;;
  esac | while IFS= read -r v; do
    [ -n "$v" ] && printf '%s=%s\t\n' "$key" "$v"
  done
  return 0
}

# Keys of a JSON object (or of one of its sections).
__putpaws_json_keys() {
  [ -f "$1" ] || return 0
  command -v ruby >/dev/null 2>&1 || return 0
  ruby -rjson -e '
    data = JSON.parse(File.read(ARGV[0], encoding: "UTF-8"))
    data = data[ARGV[1]] unless ARGV[1].to_s.empty?
    puts data.keys if data.is_a?(Hash)
  ' "$1" "${2-}" 2>/dev/null
  return 0
}

# Services with provision.json (for service= of the provisioning tasks).
__putpaws_provisioned() {
  local file name
  for file in "$(__putpaws_root)"/provisioning/*/provision.json; do
    [ -f "$file" ] || continue
    name=${file%/provision.json}
    name=${name##*/}
    echo "$name"
  done
  return 0
}

# Scripts of the environment (scripts.json), offered as run:<name>.
__putpaws_scripts() {
  local file
  [ -n "$1" ] || return 0
  file="$(__putpaws_root)/$1/scripts.json"
  [ -f "$file" ] || return 0
  command -v ruby >/dev/null 2>&1 || return 0
  ruby -rjson -e '
    data = JSON.parse(File.read(ARGV[0], encoding: "UTF-8"))
    exit unless data.is_a?(Hash)
    data.each do |name, script|
      script = {} unless script.is_a?(Hash)
      desc = script["description"].to_s
      desc = "script (launch: #{script["launch"]})" if desc.strip.empty?
      puts "run:#{name}\t#{desc.gsub(/\s+/, " ").strip}"
    end
  ' "$file" 2>/dev/null
  return 0
}

# Reads a script of scripts.json:
#   __putpaws_script_json params <file> <script>        "name<TAB>description" per param
#   __putpaws_script_json values <file> <script> <key>  the values a param takes
__putpaws_script_json() {
  [ -f "$2" ] || return 0
  command -v ruby >/dev/null 2>&1 || return 0
  ruby -rjson -e '
    mode, file, name, key = ARGV
    data = JSON.parse(File.read(file, encoding: "UTF-8"))
    script = data.is_a?(Hash) ? data[name] : nil
    params = script.is_a?(Hash) ? script["params"] : nil
    exit unless params.is_a?(Hash)
    if mode == "params"
      params.each do |param, spec|
        spec = {} unless spec.is_a?(Hash)
        notes = [spec["description"]]
        notes << "(required)" if spec["required"] == true
        notes << "(default: #{spec["default"]})" unless spec["default"].nil?
        desc = notes.compact.join(" ")
        desc = "env #{spec["env"] || param.upcase}" if desc.strip.empty?
        puts "#{param}\t#{desc.gsub(/\s+/, " ").strip}"
      end
    else
      spec = params[key]
      exit unless spec.is_a?(Hash)
      if spec["enum"].is_a?(Array)
        puts spec["enum"].map(&:to_s)
      elsif spec["type"] == "boolean"
        puts %w[true false]
      end
    end
  ' "$1" "$2" "$3" "${4-}" 2>/dev/null
  return 0
}

# Parameters of a script (run:<name>), leaving out those already given.
__putpaws_script_params() {
  local env script key desc w given
  env=$1
  script=$2
  shift 2
  [ -n "$env" ] || return 0
  __putpaws_script_json params "$(__putpaws_root)/$env/scripts.json" "$script" |
    while IFS='	' read -r key desc; do
      [ -n "$key" ] || continue
      given=
      for w in "$@"; do
        case $w in "$key="*) given=1 ;; esac
      done
      [ -n "$given" ] || printf '%s=\t%s\tscript\n' "$key" "$desc"
    done
  return 0
}

# Values of a script parameter, printed as "key=value".
__putpaws_script_values() {
  local v
  [ -n "$1" ] || return 0
  __putpaws_script_json values "$(__putpaws_root)/$1/scripts.json" "$2" "$3" |
    while IFS= read -r v; do
      [ -n "$v" ] && printf '%s=%s\t\n' "$3" "$v"
    done
  return 0
}
