require "test_helper"
require "putpaws/completion"

# install / uninstall / status, always against a throwaway home folder.
class CompletionInstallTest < Minitest::Test
  Installer = Putpaws::Completion::Installer
  ZSHRC = "export EDITOR=vim\nautoload -Uz compinit\ncompinit -u\nalias ll='ls -l'\n"

  # Answers a confirmation like a person at a terminal.
  class Terminal
    def initialize(answer)
      @answer = answer
    end

    def tty?
      true
    end

    def gets
      "#{@answer}\n"
    end
  end

  def setup
    @home = Dir.mktmpdir('putpaws-home')
    @out = StringIO.new
  end

  def teardown
    FileUtils.remove_entry(@home)
  end

  def env(shell: '/bin/zsh', **extra)
    {'HOME' => @home, 'SHELL' => shell, 'PATH' => ENV['PATH']}.merge(extra.transform_keys(&:to_s))
  end

  def installer(input: StringIO.new, **env_opts)
    Installer.new(home: @home, env: env(**env_opts), out: @out, input: input)
  end

  def path(name)
    File.join(@home, name)
  end

  def write(name, content)
    FileUtils.mkdir_p(File.dirname(path(name)))
    File.write(path(name), content)
  end

  def read(name)
    File.read(path(name))
  end

  def run_cli(*args, input: StringIO.new, **env_opts)
    out = StringIO.new
    err = StringIO.new
    status = Putpaws::Completion.run(args, out: out, err: err, input: input, env: env(**env_opts))
    [status, out.string + err.string]
  end

  def interactive(shell, code)
    cmd = shell == 'zsh' ? ['zsh', '-i', '-c', code] : ['/bin/bash', '-i', '-c', code]
    out, err, status = Open3.capture3(env, *cmd, chdir: @home)
    [out, err, status.success?]
  end

  def zsh?
    system('command -v zsh >/dev/null 2>&1')
  end

  def test_install_adds_one_guarded_line_between_marks
    write('.zshrc', ZSHRC)
    assert_equal 0, installer.install(yes: true)

    assert_equal Putpaws::Completion.script('zsh'), read('.putpaws/completion.zsh')
    assert_equal ZSHRC + <<~RC, read('.zshrc')

      # >>> putpaws completion >>>
      [ -f "$HOME/.putpaws/completion.zsh" ] && . "$HOME/.putpaws/completion.zsh"
      # <<< putpaws completion <<<
    RC
    assert_equal ZSHRC, read('.zshrc.putpaws.bak')
    assert_match(/Undo with: putpaws completion uninstall/, @out.string)
  end

  def test_installed_script_records_its_version
    installer.install(yes: true)
    assert_match(/\(putpaws #{Regexp.escape(Putpaws::VERSION)}\)/, read('.putpaws/completion.zsh').lines[1])
  end

  def test_install_again_changes_nothing_in_the_rc_and_asks_nothing
    write('.zshrc', ZSHRC)
    installer.install(yes: true)
    rc = read('.zshrc')
    File.write(path('.putpaws/completion.zsh'), 'old')

    assert_equal 0, installer.install                       # no -y, no terminal: nothing to ask
    assert_equal rc, read('.zshrc')
    assert_equal Putpaws::Completion.script('zsh'), read('.putpaws/completion.zsh')
    assert_match(/already loads it/, @out.string)
  end

  def test_an_outdated_block_is_replaced_in_place
    write('.zshrc', "before\n\n# >>> putpaws completion >>>\nsource /old/path\n# <<< putpaws completion <<<\nafter\n")
    installer.install(yes: true)
    assert_equal(
      "before\n\n# >>> putpaws completion >>>\n" +
        "[ -f \"$HOME/.putpaws/completion.zsh\" ] && . \"$HOME/.putpaws/completion.zsh\"\n" +
        "# <<< putpaws completion <<<\nafter\n",
      read('.zshrc')
    )
  end

  def test_install_creates_the_rc_when_there_is_none
    installer.install(yes: true)
    assert_match(/\A# >>> putpaws completion >>>\n/, read('.zshrc'))
    refute File.exist?(path('.zshrc.putpaws.bak'))
  end

  def test_rc_without_a_final_newline
    write('.zshrc', 'export EDITOR=vim')
    installer.install(yes: true)
    assert_match(/\Aexport EDITOR=vim\n\n# >>> putpaws completion >>>\n/, read('.zshrc'))
  end

  def test_nothing_changes_when_declined
    write('.zshrc', ZSHRC)
    assert_equal 1, installer(input: Terminal.new('n')).install
    assert_equal ZSHRC, read('.zshrc')
    refute File.exist?(path('.putpaws'))
    assert_match(/Not changed/, @out.string)
  end

  def test_nothing_changes_without_a_terminal_or_yes
    write('.zshrc', ZSHRC)
    assert_equal 1, installer.install
    assert_equal ZSHRC, read('.zshrc')
    assert_match(/pass -y/, @out.string)
  end

  def test_install_after_confirmation
    assert_equal 0, installer(input: Terminal.new('y')).install
    assert File.exist?(path('.putpaws/completion.zsh'))
  end

  def test_shell_comes_from_SHELL_or_the_argument
    installer(shell: '/usr/local/bin/bash').install(yes: true)
    assert_match(/completion\.bash/, read('.bashrc'))
    assert File.exist?(path('.putpaws/completion.bash'))
    refute File.exist?(path('.zshrc'))

    installer(shell: '/bin/bash').install(shell: 'zsh', yes: true)
    assert_match(/completion\.zsh/, read('.zshrc'))

    error = assert_raises(Putpaws::Completion::Error){ installer(shell: '/usr/bin/fish').install(yes: true) }
    assert_match(/install zsh\|bash/, error.message)
  end

  def test_zdotdir_is_respected
    write('dotfiles/.zshrc', ZSHRC)
    installer(ZDOTDIR: path('dotfiles')).install(yes: true)
    assert_match(/putpaws completion/, read('dotfiles/.zshrc'))
    refute File.exist?(path('.zshrc'))
  end

  def test_uninstall_puts_everything_back
    write('.zshrc', ZSHRC)
    write('.bashrc', "PS1='$ '\n")
    installer.install(yes: true)
    installer.install(shell: 'bash', yes: true)

    assert_equal 0, installer.uninstall(yes: true)
    assert_equal ZSHRC, read('.zshrc')
    assert_equal "PS1='$ '\n", read('.bashrc')
    refute File.exist?(path('.putpaws'))
  end

  def test_uninstall_keeps_lines_around_the_block_and_other_files
    write('.zshrc', "before\n# >>> putpaws completion >>>\nx\n# <<< putpaws completion <<<\nafter\n")
    write('.putpaws/presets/mine/preset.json', '{}')
    write('.putpaws/completion.zsh', 'x')
    installer.uninstall(yes: true)
    assert_equal "before\nafter\n", read('.zshrc')
    assert File.exist?(path('.putpaws/presets/mine/preset.json'))
    refute File.exist?(path('.putpaws/completion.zsh'))
  end

  def test_uninstall_with_nothing_installed
    write('.zshrc', ZSHRC)
    assert_equal 0, installer.uninstall
    assert_match(/Nothing to uninstall/, @out.string)
    assert_equal ZSHRC, read('.zshrc')
  end

  def test_uninstall_asks_first
    installer.install(yes: true)
    assert_equal 1, installer(input: Terminal.new('n')).uninstall
    assert File.exist?(path('.putpaws/completion.zsh'))
  end

  def test_cli
    status, out = run_cli('install', '-y')
    assert_equal 0, status, out
    assert File.exist?(path('.putpaws/completion.zsh'))
    status, out = run_cli('status')
    assert_equal 0, status, out
    assert_match(/^zsh\n  script:  .*completion\.zsh \(putpaws /, out)
    status, out = run_cli('uninstall', '--yes')
    assert_equal 0, status, out
    refute File.exist?(path('.putpaws'))
    status, out = run_cli('nope')
    assert_equal 1, status
    assert_match(/putpaws completion install \[zsh\|bash\]/, out)
    status, out = run_cli('install', shell: '/usr/bin/fish')
    assert_equal 1, status
    assert_match(/Cannot tell the shell/, out)
  end

  # --- real shells ---------------------------------------------------------

  def test_a_new_zsh_registers_putpaws_and_bundle
    skip 'zsh is not installed' unless zsh?
    write('.zshrc', ZSHRC)
    installer.install(yes: true)
    out, err, ok = interactive('zsh', 'print -r -- "R:${_comps[putpaws]-}:${_comps[bundle]-}"')
    assert ok, err
    assert_includes out, 'R:_putpaws:_putpaws_bundle'

    installer.uninstall(yes: true)
    out, err, ok = interactive('zsh', 'print -r -- "R:${_comps[putpaws]-}:${_comps[bundle]-}"')
    assert ok, err
    assert_includes out, 'R::'
  end

  def test_an_existing_bundle_completion_is_left_alone
    skip 'zsh is not installed' unless zsh?
    write('.zshrc', ZSHRC + "_my_bundle() { _default }\ncompdef _my_bundle bundle\n")
    installer.install(yes: true)
    out, err, ok = interactive('zsh', 'print -r -- "R:${_comps[putpaws]-}:${_comps[bundle]-}"')
    assert ok, err
    assert_includes out, 'R:_putpaws:_my_bundle'
  end

  def test_zsh_without_compinit_starts_quietly_and_status_says_why
    skip 'zsh is not installed' unless zsh?
    write('.zshrc', "export EDITOR=vim\n")
    installer.install(yes: true)
    out, err, ok = interactive('zsh', 'print -r -- started')
    assert ok, err
    assert_includes out, 'started'
    refute_match(/compdef|command not found/, err)

    installer.status
    assert_match(/active:  no: the completion system is not started/, @out.string)
  end

  def test_status_reports_an_active_completion
    skip 'zsh is not installed' unless zsh?
    write('.zshrc', ZSHRC)
    installer.install(yes: true)
    @out = StringIO.new
    installer.status
    assert_match(/^zsh\n  script:  .*\(putpaws #{Regexp.escape(Putpaws::VERSION)}\)\n  rc:      .*\.zshrc loads it\n  active:  yes/, @out.string)
    assert_match(/^bash\n  script:  not installed\n  rc:      .*\.bashrc does not load it\n\z/, @out.string)
  end

  def test_status_tells_an_outdated_script
    installer.install(yes: true)
    File.write(path('.putpaws/completion.zsh'), "#compdef putpaws\n# putpaws zsh completion (putpaws 0.0.1).\n")
    @out = StringIO.new
    installer.status
    assert_match(/putpaws 0\.0\.1; the next putpaws command updates it to #{Regexp.escape(Putpaws::VERSION)}/, @out.string)
  end

  def old_script(version)
    "#compdef putpaws\n# putpaws zsh completion (putpaws #{version}). Generated by `putpaws completion zsh`.\n"
  end

  def test_refresh_rewrites_a_script_of_an_older_putpaws
    installer.install(yes: true)
    rc = read('.zshrc')
    File.write(path('.putpaws/completion.zsh'), old_script('1.0.3'))
    assert_equal %w[zsh], Putpaws::Completion.refresh!(home: @home)
    assert_equal Putpaws::Completion.script('zsh'), read('.putpaws/completion.zsh')
    assert_equal rc, read('.zshrc'), 'the rc file is never touched'
    assert_empty Putpaws::Completion.refresh!(home: @home), 'nothing to do the second time'
  end

  def test_refresh_never_downgrades_or_touches_unknown_files
    write('.putpaws/completion.zsh', old_script('99.0.0'))
    write('.putpaws/completion.bash', "# my own script\n")
    assert_empty Putpaws::Completion.refresh!(home: @home)
    assert_equal old_script('99.0.0'), read('.putpaws/completion.zsh')
    assert_equal "# my own script\n", read('.putpaws/completion.bash')
  end

  def test_refresh_installs_nothing
    assert_empty Putpaws::Completion.refresh!(home: @home)
    refute File.exist?(path('.putpaws'))
    assert_empty Putpaws::Completion.refresh!(home: '')
  end

  def test_refresh_runs_before_every_command
    write('.putpaws/completion.zsh', old_script('1.0.0'))
    lib = File.expand_path('../lib', __dir__)
    bin = File.expand_path('../bin/putpaws', __dir__)
    Dir.mktmpdir('putpaws-project') do |dir|
      Open3.capture2e({'HOME' => @home}, RbConfig.ruby, "-I#{lib}", bin, '-T', chdir: dir)
    end
    assert_equal Putpaws::Completion.script('zsh'), read('.putpaws/completion.zsh')
  end

  def test_a_new_bash_registers_putpaws
    installer(shell: '/bin/bash').install(yes: true)
    out, _err, _ok = interactive('bash', 'complete -p putpaws')
    assert_includes out, 'complete -o nospace -F _putpaws putpaws'
  end
end
