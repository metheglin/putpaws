require "test_helper"
require "putpaws/completion"
require "putpaws/ecs/launch_request"

# The completion scripts run in the real shells against a project folder.
class CompletionTest < Putpaws::TestCase
  BASH = '/bin/bash'

  def setup
    super
    write_project(schedules: {nightly: {launch: 'seed', schedule_expression: 'rate(1 day)'}})
    write_json('minaone-staging/application.json', application_data.merge(cluster: 'minaone-staging'))
    write_json('provisioning/minaone-production/provision.json', {service_name: ENVIRONMENT})
    write_json('operators.json', {developer: {groups: %w[logs]}})
    write_json("#{ENVIRONMENT}/scripts.json", {
      migrate: {description: "DB\tmigration\nnow", launch: 'app', command: 'bin/rails db:migrate'},
      seed: {launch: 'seed'},
      notify: {
        launch: 'app',
        command: ['bin/rails', 'runner', "User.find(ENV['USER_ID']).notify!"],
        params: {
          user_id: {type: 'integer', required: true, description: 'users.id'},
          channel: {enum: %w[mail slack], default: 'mail'},
          dry_run: {type: 'boolean', default: true},
          note: {},
        },
      },
    })
    @scripts = {}
    %w[zsh bash].each do |shell|
      path = File.join(project_dir, "putpaws.#{shell}")
      File.write(path, Putpaws::Completion.script(shell))
      @scripts[shell] = path
    end
  end

  def shell_available?(shell)
    system("command -v #{shell} >/dev/null 2>&1")
  end

  def run_shell(shell, code)
    out, status = Open3.capture2e(shell == 'zsh' ? 'zsh' : BASH, '-c', code, chdir: project_dir)
    assert status.success?, out
    out
  end

  # Candidates of the shared logic: [[word, description], ...]
  def candidates(shell, cur, *words)
    skip "#{shell} is not installed" unless shell_available?(shell)
    args = ([cur] + words).map{|w| "'#{w}'"}.join(' ')
    run_shell(shell, ". #{@scripts[shell]} >/dev/null 2>&1; __putpaws_candidates #{args}")
      .lines.map{|l| l.chomp.split("\t", 2)}
  end

  def names(shell, cur, *words)
    candidates(shell, cur, *words).map(&:first)
  end

  # What bash puts into COMPREPLY for the line typed so far.
  def bash_reply(line)
    code = <<~'SH'.sub('@SCRIPT@', @scripts['bash']).sub('@LINE@', line)
      . @SCRIPT@
      # What readline uses by default; an interactive bash sets it, `bash -c` does not.
      COMP_WORDBREAKS=$' \t\n"\'><=;|&(:'
      COMP_LINE='@LINE@'; COMP_POINT=${#COMP_LINE}
      _putpaws
      for r in "${COMPREPLY[@]}"; do printf '%s\n' "$r"; done
    SH
    run_shell('bash', code).lines.map(&:chomp)
  end

  def public_tasks
    out, ok = putpaws('-T')
    assert ok, out
    out.lines.map{|l| l[/\Aputpaws (\S+)/, 1]}.compact - Putpaws::Completion::HIDDEN_TASKS
  end

  def test_completion_command_prints_the_scripts
    %w[zsh bash].each do |shell|
      out, ok = putpaws('completion', shell)
      assert ok, out
      assert_equal Putpaws::Completion.script(shell), out
    end
    assert_match(/\A#compdef putpaws\n/, Putpaws::Completion.script('zsh'))
    out, ok = putpaws('completion', 'fish')
    refute ok
    assert_match(/putpaws completion zsh\|bash/, out)
  end

  def test_scripts_are_valid
    assert run_shell('bash', "#{BASH} -n #{@scripts['bash']} && echo ok").include?('ok')
    skip 'zsh is not installed' unless shell_available?('zsh')
    assert run_shell('zsh', "zsh -n #{@scripts['zsh']} && echo ok").include?('ok')
  end

  def test_first_argument_offers_environments_and_tasks_without_one
    %w[bash zsh].each do |shell|
      first = names(shell, '')
      assert_equal %w[minaone-production minaone-staging], first.first(2), shell
      refute_includes first, 'provisioning', shell
      assert_includes first, 'up', shell
      refute_includes first, 'ecs:run', shell
    end
  end

  def test_after_an_environment_its_tasks_are_offered
    %w[bash zsh].each do |shell|
      tasks = names(shell, '', ENVIRONMENT)
      assert_includes tasks, 'ecs:run', shell
      refute_includes tasks, 'up', shell
      refute_includes tasks, ENVIRONMENT, shell
    end
  end

  # Every task of `putpaws -T` is offered in exactly one place, so a task
  # added later cannot be forgotten here.
  def test_offered_tasks_follow_the_task_list
    offered = names('bash', '') - %w[minaone-production minaone-staging completion]
    # run:<script> come from scripts.json, not from the task list.
    offered += names('bash', '', ENVIRONMENT).reject{|t| t.start_with?('run:')}
    assert_equal public_tasks.sort, offered.sort
  end

  def test_parameters_of_ecs_run_cover_what_it_reads
    params = names('bash', '', ENVIRONMENT, 'ecs:run').map{|w| w.chomp('=')}
    expected = Putpaws::Ecs::LaunchRequest::OVERRIDE_PARAMS.keys + %w[launch save dry wait started_by group]
    assert_empty expected - params
    assert(names('bash', '', ENVIRONMENT, 'ecs:run').all?{|w| w.end_with?('=')})
    shell_params = names('bash', '', ENVIRONMENT, 'ecs:shell').map{|w| w.chomp('=')}
    assert_empty %w[launch ttl keep started_by group] - shell_params
  end

  def test_given_parameters_are_not_offered_again
    params = names('bash', '', ENVIRONMENT, 'ecs:run', 'launch=app', 'cpu=1024')
    refute_includes params, 'launch='
    refute_includes params, 'cpu='
    assert_includes params, 'memory='
  end

  def test_values_come_from_the_settings
    %w[bash zsh].each do |shell|
      assert_equal %w[launch=app launch=migrate launch=seed], names(shell, 'launch=', ENVIRONMENT, 'ecs:run'), shell
      assert_equal %w[schedule=nightly], names(shell, 'schedule=', ENVIRONMENT, 'scheduler:deploy'), shell
      assert_equal ["network=#{ENVIRONMENT}", "network=#{ENVIRONMENT}-public"], names(shell, 'network=', ENVIRONMENT, 'ecs:run'), shell
      assert_includes names(shell, 'target=', ENVIRONMENT, 'ecs:run'), "target=#{ENVIRONMENT}-seed", shell
      assert_equal %w[profile=developer], names(shell, 'profile=', ENVIRONMENT, 'iam:grant'), shell
      assert_equal ["service=#{ENVIRONMENT}"], names(shell, 'service=', 'up'), shell
      assert_equal %w[capacity_provider=FARGATE capacity_provider=FARGATE_SPOT], names(shell, 'capacity_provider=', ENVIRONMENT, 'ecs:run'), shell
    end
  end

  def test_launches_of_the_other_environment_are_not_mixed_in
    write_json('minaone-staging/launch.json', {staging_only: {target: 'x', network: 'y'}})
    assert_equal %w[launch=staging_only], names('bash', 'launch=', 'minaone-staging', 'ecs:run')
    assert_empty names('bash', 'launch=', 'ecs:run')
  end

  def test_scripts_are_offered_as_run_tasks
    %w[bash zsh].each do |shell|
      tasks = names(shell, '', ENVIRONMENT)
      assert_includes tasks, 'run:migrate', shell
      assert_includes tasks, 'run:seed', shell
      assert_includes tasks, 'script:list', shell
      assert_equal %w[run:migrate run:seed run:notify], tasks.grep(/\Arun:/), shell
      assert_empty names(shell, '', 'minaone-staging').grep(/\Arun:/), shell
    end
    lines = candidates('bash', '', ENVIRONMENT)
    assert_includes lines, ["run:migrate", "DB migration now"]
    assert_includes lines, ["run:seed", "script (launch: seed)"]
  end

  def test_parameters_of_run_scripts_cover_what_they_read
    params = names('bash', '', ENVIRONMENT, 'run:migrate').map{|w| w.chomp('=')}
    expected = Putpaws::Ecs::LaunchRequest::OVERRIDE_PARAMS.keys - %w[target network] + %w[dry wait yes started_by group]
    assert_equal expected.sort, params.sort
    assert_equal %w[yes=true], names('bash', 'yes=', ENVIRONMENT, 'run:migrate')
  end

  def test_parameters_of_a_script_are_offered
    %w[bash zsh].each do |shell|
      params = names(shell, '', ENVIRONMENT, 'run:notify')
      assert_empty %w[user_id= channel= dry_run= note= cmd= wait= yes=] - params, shell
      refute_includes names(shell, '', ENVIRONMENT, 'run:notify', 'user_id=1'), 'user_id=', shell
      refute_includes names(shell, '', ENVIRONMENT, 'run:seed'), 'user_id=', shell
      assert_equal %w[channel=mail channel=slack], names(shell, 'channel=', ENVIRONMENT, 'run:notify'), shell
      assert_equal %w[dry_run=true dry_run=false], names(shell, 'dry_run=', ENVIRONMENT, 'run:notify'), shell
      assert_empty names(shell, 'note=', ENVIRONMENT, 'run:notify'), shell
    end
    lines = candidates('bash', '', ENVIRONMENT, 'run:notify')
    # The third field marks the parameters of the script itself.
    assert_includes lines, ['user_id=', "users.id (required)\tscript"]
    assert_includes lines, ['channel=', "(default: mail)\tscript"]
    assert_includes lines, ['note=', "env NOTE\tscript"]
    assert_includes lines, ['cmd=', 'command to run']
    assert_equal 'user_id=', lines.first.first, 'the parameters of the script come first'
    assert_equal ['channel='], bash_reply("putpaws #{ENVIRONMENT} run:notify cha")
    assert_equal ['slack '], bash_reply("putpaws #{ENVIRONMENT} run:notify channel=sl")
  end

  def test_completion_offers_the_shells
    assert_equal %w[install uninstall status zsh bash], names('bash', '', 'completion')
    assert_equal %w[zsh bash], names('bash', '', 'completion', 'install')
    assert_empty names('bash', '', 'completion', 'zsh')
  end

  def test_bash_replies
    assert_equal ['minaone-production '], bash_reply('putpaws minaone-p')
    # bash breaks words at `:` and `=`: only the part after the break is supplied.
    assert_equal ['run '], bash_reply("putpaws #{ENVIRONMENT} ecs:r")
    assert_equal ['launch='], bash_reply("putpaws #{ENVIRONMENT} ecs:run lau")
    assert_equal ['seed '], bash_reply("putpaws #{ENVIRONMENT} ecs:run launch=se")
    assert_equal ['list '], bash_reply("putpaws #{ENVIRONMENT} launch:l")
    assert_equal ['migrate '], bash_reply("putpaws #{ENVIRONMENT} run:m")
    assert_equal ['launch='], bash_reply("bin/putpaws #{ENVIRONMENT} ecs:run lau")
    assert_equal %w[info iam:grant], bash_reply("putpaws #{ENVIRONMENT} i").map(&:strip)
    assert_empty bash_reply("putpaws #{ENVIRONMENT} ecs:run launch=nope")
  end

  # zsh: what _putpaws hands to _describe (the completion system is stubbed).
  def test_zsh_hands_parameters_without_a_trailing_space
    skip 'zsh is not installed' unless shell_available?('zsh')
    code = <<~ZSH
      compdef() { : }
      _describe() { local name=$4; print -r -- "$3|${(j:,:)${(P@)name}}|${@[5,-1]}" }
      . #{@scripts['zsh']}
      words=(putpaws #{ENVIRONMENT} ecs:r); CURRENT=3; PREFIX=ecs:r; _putpaws
      words=(putpaws #{ENVIRONMENT} ecs:run lau); CURRENT=4; PREFIX=lau; _putpaws
    ZSH
    out = run_shell('zsh', code)
    assert_match(/^putpaws\|.*ecs\\:run:Run a command on a temporary task.*\|$/, out)
    assert_match(/^parameter\|.*launch=:name in launch\.json.*\|-S $/, out)
  end

  def test_zsh_shows_the_parameters_of_a_script_in_their_own_group
    skip 'zsh is not installed' unless shell_available?('zsh')
    code = <<~ZSH
      compdef() { : }
      _describe() { local name=$4; print -r -- "$3|${(j:,:)${(P@)name}}|${@[5,-1]}" }
      . #{@scripts['zsh']}
      words=(putpaws #{ENVIRONMENT} run:notify ''); CURRENT=4; PREFIX=; _putpaws
    ZSH
    out = run_shell('zsh', code)
    own = out[/^script parameter\|(.*)\|(.*)$/, 1]
    assert_equal 'user_id=:users.id (required),channel=:(default: mail),dry_run=:(default: true),note=:env NOTE', own
    assert_match(/^script parameter\|.*\|-S  -J script-parameters$/, out)
    assert_match(/^parameter\|cmd=:command to run,/, out)
    refute_match(/^parameter\|.*user_id=/, out)
  end
end
