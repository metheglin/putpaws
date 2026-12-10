require "test_helper"
require "putpaws/script_config"
require "putpaws/ecs/script_task"

class ScriptTest < Putpaws::TestCase
  SCRIPTS = {
    migrate: {
      description: 'DB migration',
      launch: 'app',
      command: 'bin/rails db:migrate',
      wait: true,
      confirm: true,
    },
    seed: {
      launch: 'seed',
      cpu: 4096,
      memory: 16384,
      env: {BATCH: '500'},
      group: 'seed',
    },
    bare: {launch: 'app'},
  }

  # Replace RunCommand.new for the block (minitest 6 has no stub).
  def stub_runner(factory)
    klass = Putpaws::Ecs::RunCommand
    klass.define_singleton_method(:new){|*args, **| factory.call(*args) }
    yield
  ensure
    # Removing the singleton method brings Class#new back.
    klass.singleton_class.send(:remove_method, :new)
  end

  def write_scripts(scripts = SCRIPTS)
    write_project
    write_json("#{ENVIRONMENT}/scripts.json", scripts)
  end

  def script(name)
    Putpaws::ScriptConfig.find!(application, name)
  end

  def request(name, params = {})
    Putpaws::Ecs::ScriptRequest.new(application: application, name: name, params: params)
  end

  # --- scripts.json -------------------------------------------------------

  def test_script_holds_a_launch_overrides_and_options
    write_scripts
    migrate = script('migrate')
    assert_equal 'app', migrate.launch
    assert_equal({command: 'bin/rails db:migrate'}, migrate.overrides)
    assert_equal 'DB migration', migrate.description
    assert migrate.wait?
    assert migrate.confirm?
    assert_equal %w[migrate seed bare], Putpaws::ScriptConfig.all(application).map(&:name)
  end

  def test_overrides_apply_on_top_of_the_launch
    write_scripts
    launch = script('seed').resolve
    assert_equal "#{ENVIRONMENT}-seed", launch.target.name
    assert_equal 4096, launch.cpu
    assert_equal({'RAILS_LOG_LEVEL' => 'info', 'BATCH' => '500'}, launch.env)
    assert_equal "bin/rails runner 'p Seed.new.perform'", launch.command
  end

  def test_labels_default_to_putpaws_run_and_the_script_name
    write_scripts
    assert_equal 'putpaws-run', script('migrate').started_by
    assert_equal 'putpaws-run:migrate', script('migrate').group
    assert_equal 'seed', script('seed').group
  end

  def test_launch_is_required
    write_scripts(broken: {command: 'ls'})
    error = assert_raises(Putpaws::ConfigError){ script('broken') }
    assert_match(/needs `launch`/, error.message)
  end

  def test_unknown_keys_are_an_error
    write_scripts(typo: {launch: 'app', comand: 'ls'})
    error = assert_raises(Putpaws::ConfigError){ script('typo') }
    assert_match(/unknown `comand`/, error.message)
  end

  def test_target_and_network_belong_to_the_launch
    write_scripts(other: {launch: 'app', network: "#{ENVIRONMENT}-public"})
    assert_raises(Putpaws::ConfigError){ script('other') }
  end

  def test_option_types_are_checked
    write_scripts(bad: {launch: 'app', wait: 'yes'})
    assert_raises(Putpaws::ConfigError){ script('bad') }
    write_scripts(bad: {launch: 'app', group: 3})
    assert_raises(Putpaws::ConfigError){ script('bad') }
  end

  def test_unknown_script_lists_the_available_ones
    write_scripts
    error = assert_raises(Putpaws::ConfigError){ script('nope') }
    assert_match(/Script not found: nope/, error.message)
    assert_match(/Available: migrate, seed, bare/, error.message)
  end

  def test_unknown_launch_is_reported
    write_scripts(lost: {launch: 'nope', command: 'ls'})
    assert_raises(Putpaws::ConfigError){ script('lost').resolve }
  end

  # --- command line over the script ---------------------------------------

  def test_command_line_wins_over_the_script
    write_scripts
    req = request('seed', 'cpu' => '8192', 'memory' => '32768', 'env' => 'BATCH=1000 EXTRA=1', 'cmd' => 'ls')
    launch = req.resolve
    assert_equal 8192, launch.cpu
    assert_equal({'RAILS_LOG_LEVEL' => 'info', 'BATCH' => '1000', 'EXTRA' => '1'}, launch.env)
    assert_equal 'ls', launch.command
  end

  def test_labels_and_wait_from_the_command_line
    write_scripts
    assert_equal({started_by: 'putpaws-run', group: 'putpaws-run:migrate'}, request('migrate').labels)
    assert_equal({started_by: 'me', group: 'g'}, request('migrate', 'started_by' => 'me', 'group' => 'g').labels)
    assert request('migrate').wait?
    refute request('migrate', 'wait' => 'false').wait?
    refute request('seed').wait?
    assert request('seed', 'wait' => 'true').wait?
  end

  def test_yes_skips_the_confirmation
    write_scripts
    assert request('migrate').confirm?
    refute request('migrate', 'yes' => 'true').confirm?
    refute request('seed').confirm?
  end

  def test_launch_and_network_are_not_taken
    write_scripts
    %w[launch target network save].each do |key|
      error = assert_raises(Putpaws::ConfigError){ request('seed', key => 'x').overrides }
      assert_match(/does not take #{key}=/, error.message)
    end
  end

  # --- running ------------------------------------------------------------

  def test_declined_confirmation_starts_nothing
    write_scripts
    io = StringIO.new
    prompt = Putpaws::FakePrompt.new(yes: false)
    stub_runner(->(*){ flunk 'must not start a task' }) do
      Putpaws::Ecs::ScriptTask.run(application, 'migrate', params: {}, io: io, prompt: prompt)
    end
    assert_equal ['Run script `migrate` on minaone-production?'], prompt.questions
    assert_match(/"command": "bin\/rails db:migrate"/, io.string)
    assert_match(/Canceled\./, io.string)
  end

  def test_accepted_confirmation_starts_the_task_with_the_labels
    write_scripts
    calls = []
    runner = Object.new
    runner.define_singleton_method(:execute){|**kw| calls << kw }
    prompt = Putpaws::FakePrompt.new(yes: true)
    stub_runner(->(launch){ assert_equal 'bin/rails db:migrate', launch.command; runner }) do
      Putpaws::Ecs::ScriptTask.run(application, 'migrate', params: {}, io: StringIO.new, prompt: prompt)
    end
    assert_equal 1, calls.size
    assert_equal({started_by: 'putpaws-run', group: 'putpaws-run:migrate'}, calls.first[:labels])
    assert_equal true, calls.first[:wait]
  end

  def test_a_script_without_confirm_does_not_ask
    write_scripts
    calls = []
    runner = Object.new
    runner.define_singleton_method(:execute){|**kw| calls << kw }
    prompt = Putpaws::FakePrompt.new(yes: false)
    stub_runner(->(_){ runner }) do
      Putpaws::Ecs::ScriptTask.run(application, 'seed', params: {}, io: StringIO.new, prompt: prompt)
    end
    assert_empty prompt.questions
    assert_equal({started_by: 'putpaws-run', group: 'seed'}, calls.first[:labels])
    assert_equal false, calls.first[:wait]
  end

  def test_a_script_needs_a_command
    write_scripts
    error = assert_raises(Putpaws::Error){ Putpaws::Ecs::ScriptTask.run(application, 'bare', params: {}, io: StringIO.new) }
    assert_match(/has no command/, error.message)
  end

  def test_script_name_of_a_task_name
    assert_equal 'migrate', Putpaws::Ecs::ScriptTask.script_name('run:migrate')
    assert_nil Putpaws::Ecs::ScriptTask.script_name('run:')
    assert_nil Putpaws::Ecs::ScriptTask.script_name('ecs:run')
  end

  # RunCommand#execute is shared by ecs:run and run:<script>.
  Obj = Struct.new(:failures, :tasks, :task_arn, :last_status, :stopped_reason, :containers, :name, :exit_code, keyword_init: true)

  class FakeEcs
    attr_reader :run_params
    def initialize(exit_code)
      @exit_code = exit_code
    end

    def run_task(params)
      @run_params = params
      Obj.new(failures: [], tasks: [Obj.new(task_arn: 'arn:aws:ecs:x:1:task/c/abc123')])
    end

    def describe_tasks(**)
      container = Obj.new(name: 'app', exit_code: @exit_code)
      task = Obj.new(task_arn: 'arn:aws:ecs:x:1:task/c/abc123', last_status: 'STOPPED',
        stopped_reason: 'Essential container in task exited', containers: [container])
      Obj.new(tasks: [task])
    end
  end

  def test_execute_waits_and_checks_the_exit_code
    write_scripts
    launch = script('migrate').resolve
    io = StringIO.new
    ecs = FakeEcs.new(0)
    Putpaws::Ecs::RunCommand.new(launch, ecs_client: ecs).execute(labels: {started_by: 'a', group: 'b'}, wait: true, io: io)
    assert_equal 'b', ecs.run_params[:group]
    assert_match(/Task started: abc123 \[b\]/, io.string)
    assert_match(/Command succeeded\./, io.string)

    failing = Putpaws::Ecs::RunCommand.new(launch, ecs_client: FakeEcs.new(1))
    error = assert_raises(RuntimeError){ failing.execute(labels: {started_by: 'a', group: 'b'}, wait: true, io: StringIO.new) }
    assert_match(/exit code: 1/, error.message)
  end

  def test_execute_without_wait_returns_after_starting
    write_scripts
    io = StringIO.new
    Putpaws::Ecs::RunCommand.new(script('seed').resolve, ecs_client: FakeEcs.new(1)).execute(labels: {started_by: 'a', group: 'b'}, wait: false, io: io)
    assert_match(/terminates itself/, io.string)
  end

  # --- params -------------------------------------------------------------

  NOTIFY = {
    launch: 'app',
    command: ['bin/rails', 'runner', "User.find(ENV['USER_ID']).notify!"],
    params: {
      user_id: {env: 'USER_ID', type: 'integer', required: true, description: 'users.id'},
      batch: {type: 'integer', default: 500},
      ratio: {type: 'number', default: 0.5},
      dry_run: {type: 'boolean', default: true},
      channel: {enum: %w[mail slack], default: 'mail'},
      note: {env: 'NOTE'},
    },
  }

  def param_script(params)
    write_scripts(p: {launch: 'app', command: 'ls', params: params})
    script('p')
  end

  def test_params_are_read_with_their_rules
    write_scripts(notify: NOTIFY)
    params = script('notify').params
    assert_equal %w[user_id batch ratio dry_run channel note], params.map(&:name)
    user_id = script('notify').param('user_id')
    assert_equal 'USER_ID', user_id.env
    assert user_id.required?
    assert_equal 'BATCH', script('notify').param('batch').env
    assert_equal '500', script('notify').param('batch').default
    assert_equal '0.5', script('notify').param('ratio').default
    assert_equal 'true', script('notify').param('dry_run').default
    assert_equal %w[mail slack], script('notify').param('channel').enum
  end

  def test_values_become_the_env_of_the_task_with_defaults
    write_scripts(notify: NOTIFY)
    req = request('notify', 'user_id' => '123', 'channel' => 'slack')
    assert_equal({'user_id' => '123', 'batch' => '500', 'ratio' => '0.5', 'dry_run' => 'true', 'channel' => 'slack'}, req.param_values)
    launch = req.resolve
    assert_equal({'USER_ID' => '123', 'BATCH' => '500', 'RATIO' => '0.5', 'DRY_RUN' => 'true', 'CHANNEL' => 'slack'}, launch.env)
    refute launch.env.key?('NOTE'), 'a param without value or default sets no env'
    assert_equal ['bin/rails', 'runner', "User.find(ENV['USER_ID']).notify!"], launch.command_array
  end

  def test_values_are_passed_as_they_are
    write_scripts(notify: NOTIFY)
    note = %q{it's "fine"; rm -rf / $(x)}
    launch = request('notify', 'user_id' => '1', 'note' => note).resolve
    assert_equal note, launch.env['NOTE']
    assert_equal ['bin/rails', 'runner', "User.find(ENV['USER_ID']).notify!"], launch.command_array
  end

  def test_types_check_the_form_of_values
    write_scripts(notify: NOTIFY)
    {
      'user_id' => ['12a', '1.5', ''],
      'ratio' => ['abc', '1.'],
      'dry_run' => ['maybe'],
      'channel' => ['sms'],
    }.each do |key, bads|
      bads.each do |bad|
        values = {'user_id' => '1'}.merge(key => bad)
        assert_raises(Putpaws::ConfigError, "#{key}=#{bad}"){ request('notify', values).param_values }
      end
    end
    values = request('notify', 'user_id' => '-7', 'ratio' => '12', 'dry_run' => 'NO').param_values
    assert_equal '-7', values['user_id']
    assert_equal '12', values['ratio']
    assert_equal 'false', values['dry_run']
  end

  def test_leading_zeros_stay_as_they_are
    param_script(code: {})
    assert_equal({'code' => '00123'}, request('p', 'code' => '00123').param_values)
  end

  def test_required_params_must_be_given
    write_scripts(notify: NOTIFY)
    error = assert_raises(Putpaws::ConfigError){ request('notify').param_values }
    assert_match(/needs user_id=/, error.message)
    assert_match(/user_id \(USER_ID, integer, required\)  users.id/, error.message)
  end

  def test_unknown_params_are_an_error
    write_scripts(notify: NOTIFY)
    error = assert_raises(Putpaws::ConfigError){ request('notify', 'user_id' => '1', 'usr_id' => '2').overrides }
    assert_match(/does not take usr_id=/, error.message)
    assert_match(/it takes user_id= batch=/, error.message)
  end

  def test_only_command_line_names_are_taken_as_params
    write_scripts(notify: NOTIFY)
    env = {'user_id' => '1', 'batch' => '9', 'HOME' => '/x'}
    req = Putpaws::Ecs::ScriptRequest.new(application: application, name: 'notify', params: env, given: %w[user_id])
    req.overrides
    assert_equal '500', req.param_values['batch']
  end

  def test_command_line_env_wins_over_param_values
    write_scripts(notify: NOTIFY)
    launch = request('notify', 'user_id' => '1', 'env' => 'BATCH=1').resolve
    assert_equal '1', launch.env['BATCH']
  end

  def test_defaults_are_checked_when_read
    assert_raises(Putpaws::ConfigError){ param_script(n: {type: 'integer', default: 'abc'}) }
    assert_raises(Putpaws::ConfigError){ param_script(n: {type: 'integer', default: 1.5}) }
    assert_raises(Putpaws::ConfigError){ param_script(n: {enum: %w[a b], default: 'c'}) }
    assert_raises(Putpaws::ConfigError){ param_script(n: {type: 'boolean', default: 'maybe'}) }
    assert_equal 'false', param_script(n: {type: 'boolean', default: false}).param('n').default
  end

  def test_invalid_param_definitions
    {
      'required and default' => {n: {required: true, default: 1}},
      'unknown key' => {n: {defualt: 1}},
      'unknown type' => {n: {type: 'date'}},
      'reserved name' => {cpu: {}},
      'bad name' => {'1x': {}},
      'bad env' => {n: {env: 'A-B'}},
      'same env' => {a: {env: 'X'}, b: {env: 'X'}},
      'empty enum' => {n: {enum: []}},
      'enum of other type' => {n: {type: 'integer', enum: [1, 'x']}},
      'not an object' => {n: 'USER_ID'},
    }.each do |label, params|
      assert_raises(Putpaws::ConfigError, label){ param_script(params) }
    end
    write_scripts(p: {launch: 'app', params: []})
    assert_raises(Putpaws::ConfigError){ script('p') }
  end

  # Every name run:<script> reads itself is reserved.
  def test_reserved_names_cover_what_run_reads
    reads = Putpaws::Ecs::LaunchRequest::OVERRIDE_PARAMS.keys + Putpaws::Ecs::ScriptRequest::REJECTED_PARAMS + %w[started_by group wait dry yes]
    assert_equal reads.uniq.sort, Putpaws::ScriptConfig::RESERVED_PARAMS.sort
  end

  # --- the real command ---------------------------------------------------

  def test_cli_params
    write_scripts(notify: NOTIFY)
    out, ok = putpaws(ENVIRONMENT, 'run:notify', 'user_id=42', 'note=hello world', 'dry=true')
    assert ok, out
    shown = JSON.parse(out[out.index('{')..])
    assert_equal({'user_id' => '42', 'batch' => '500', 'ratio' => '0.5', 'dry_run' => 'true', 'channel' => 'mail', 'note' => 'hello world'}, shown['params'])
    assert_equal '42', shown['launch']['env']['USER_ID']

    out, ok = putpaws(ENVIRONMENT, 'run:notify', 'dry=true')
    refute ok
    assert_match(/needs user_id=/, out)

    out, ok = putpaws(ENVIRONMENT, 'run:notify', 'user_id=x', 'dry=true')
    refute ok
    assert_match(/user_id=x: must be an integer/, out)

    out, ok = putpaws(ENVIRONMENT, 'run:notify', 'user_id=1', 'usr=1', 'dry=true')
    refute ok
    assert_match(/does not take usr=/, out)
  end

  def test_cli_script_list_shows_params
    write_scripts(notify: NOTIFY)
    out, ok = putpaws(ENVIRONMENT, 'script:list')
    assert ok, out
    assert_match(/^  user_id=  \(USER_ID, integer, required\)  users.id$/, out)
    assert_match(/^  batch=  \(BATCH, integer, default: 500\)$/, out)
    assert_match(/^  channel=  \(CHANNEL, one of mail\/slack, default: mail\)$/, out)
  end


  def test_cli_dry_run
    write_scripts
    out, ok = putpaws(ENVIRONMENT, 'run:seed', 'memory=32768', 'dry=true')
    assert ok, out
    shown = JSON.parse(out[out.index('{')..])
    assert_equal 'seed', shown['script']
    assert_equal 32768, shown['launch']['memory']
    assert_equal 4096, shown['launch']['cpu']
    assert_equal 'seed', shown['group']
    assert_equal 'putpaws-run', shown['started_by']
    assert_equal false, shown['wait']
  end

  def test_cli_dry_run_does_not_ask_even_with_confirm
    write_scripts
    out, ok = putpaws(ENVIRONMENT, 'run:migrate', 'dry=true')
    assert ok, out
    assert_equal 'putpaws-run:migrate', JSON.parse(out[out.index('{')..])['group']
  end

  def test_cli_unknown_script
    write_scripts
    out, ok = putpaws(ENVIRONMENT, 'run:nope')
    refute ok
    assert_match(/Script not found: nope/, out)
    refute_match(/Don't know how to build/, out)
  end

  def test_cli_needs_the_environment
    write_scripts
    out, ok = putpaws('run:seed')
    refute ok
    assert_match(/Please specify the environment first/, out)
  end

  def test_cli_without_scripts_json
    write_project
    out, ok = putpaws(ENVIRONMENT, 'run:seed')
    refute ok
    assert_match(/Script not found: seed/, out)
  end

  def test_cli_script_list_and_info
    write_scripts
    out, ok = putpaws(ENVIRONMENT, 'script:list')
    assert ok, out
    assert_match(/^run:migrate\s+DB migration\n  launch: app command: bin\/rails db:migrate \(wait\) \(confirm\)$/, out)
    assert_match(/^run:seed\s*\n  launch: seed$/, out)

    out, ok = putpaws(ENVIRONMENT, 'info')
    assert ok, out
    assert_match(/^scripts:\n  run:migrate:\s+launch=app DB migration$/, out)
  end
end
