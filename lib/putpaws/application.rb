module Putpaws
  class Application < Rake::Application
    def initialize
      super
      @rakefiles = %w{putpawsfile Putpawsfile putpawsfile.rb Putpawsfile.rb}
    end

    def name
      "putpaws"
    end

    def run(argv = ARGV)
      Rake.application = self
      super
    end

    # Names given as key=value on the command line. Rake only puts them in
    # ENV, where they cannot be told apart from the variables of the shell.
    def command_line_params
      @command_line_params ||= []
    end

    def collect_command_line_tasks(args)
      args.each do |arg|
        command_line_params << $1 if arg =~ /^(\w+)=(.*)$/m
      end
      super
    end

    # run:<name> starts a script of scripts.json. Those tasks are defined
    # when asked for, since the environment is known only at that point.
    def [](task_name, scopes = nil)
      require "putpaws/ecs/script_task"
      script_name = Putpaws::Ecs::ScriptTask.script_name(task_name)
      if script_name && !lookup(task_name.to_s, scopes)
        Putpaws::Ecs::ScriptTask.define(script_name)
      end
      super
    end

    # Mistakes in settings or parameters (Putpaws::Error) are answered with
    # the message alone; a backtrace would only bury it. --trace shows it.
    def display_error_message(ex)
      if ex.is_a?(Putpaws::Error) && !options.trace
        trace "#{name} aborted!"
        trace ex.message
      else
        super
      end
    end

    def find_rakefile_location
      putpawsfile = File.expand_path(File.join(File.dirname(__FILE__), "..", "Putpawsfile"))
      if (location = super).nil?
        [putpawsfile, Dir.pwd]
      else
        location
      end
    end
  end
end
