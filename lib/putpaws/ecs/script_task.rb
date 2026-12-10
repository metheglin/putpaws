require "json"
require "putpaws/dsl"
require "putpaws/prompt"
require "putpaws/ecs/run_command"
require "putpaws/ecs/script_request"

module Putpaws::Ecs
  # `run:<name>` is not defined up front: scripts belong to an environment,
  # which is only known once the command line is read. Putpaws::Application
  # defines the task when it is asked for one that does not exist yet.
  module ScriptTask
    PREFIX = 'run:'
    extend Putpaws::DSL

    def self.script_name(task_name)
      name = task_name.to_s
      name.start_with?(PREFIX) && name.length > PREFIX.length ? name[PREFIX.length..] : nil
    end

    def self.define(script_name)
      Rake::Task.define_task("#{PREFIX}#{script_name}") do
        app = Rake.application
        given = app.respond_to?(:command_line_params) ? app.command_line_params : []
        run(fetch(:app), script_name, given: given)
      end
    end

    def self.run(app, script_name, params: ENV, given: nil, io: $stdout, prompt: nil)
      request = ScriptRequest.new(application: app, name: script_name, params: params, given: given)
      launch = request.resolve
      if launch.command.nil?
        raise Putpaws::Error,
          "Script `#{script_name}` has no command. Write `command` in the script or in launch `#{request.script.launch}`."
      end
      labels = request.labels
      summary = {script: script_name}
      values = request.param_values
      summary[:params] = values unless values.empty?
      summary = summary.merge(launch.describe).merge(labels).merge(wait: request.wait?)
      if request.dry?
        io.puts JSON.pretty_generate(summary)
        return
      end
      if request.confirm?
        io.puts JSON.pretty_generate(summary)
        prompt ||= Putpaws::Prompt.safe
        unless prompt.yes?("Run script `#{script_name}` on #{app.name}?", default: false)
          io.puts "Canceled."
          return
        end
      end
      RunCommand.new(launch).execute(labels: labels, wait: request.wait?, io: io)
    end
  end
end
