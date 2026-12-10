require 'putpaws/script_config'
require 'putpaws/ecs/launch_request'

module Putpaws::Ecs
  # What `putpaws <environment> run:<name>` was asked to do: the script of
  # scripts.json plus the command-line parameters, which win over it.
  #
  #   <param>=...                          a parameter of the script (`params`), passed as its env
  #   cmd= cpu= memory= env= ...           override the launch for this run only
  #   wait=true|false                      override `wait` of the script
  #   started_by=... group=...             override the labels of the script
  #   dry=true                             show what would be started, start nothing
  #   yes=true                             skip the confirmation of `confirm: true`
  class ScriptRequest
    # The launch and where it runs are what the script is about; give
    # ecs:run those parameters instead.
    REJECTED_PARAMS = %w[launch target network save]
    FALSE_WORDS = %w[false 0 no off]

    attr_reader :application, :name, :params, :given

    # params: where the values are read (ENV under rake).
    # given:  names written on the command line as key=value. Script
    #         parameters are read only from these, so a variable that merely
    #         exists in the shell is never taken for one. Defaults to the keys
    #         of params, or nothing for ENV.
    def initialize(application:, name:, params: ENV, given: nil)
      @application = application
      @name = name.to_s
      @params = params
      @given = (given || (params.equal?(ENV) ? [] : params.keys)).map(&:to_s)
    end

    def script
      @script ||= Putpaws::ScriptConfig.find!(application, name)
    end

    def overrides
      rejected = REJECTED_PARAMS.select{|key| present?(key)}
      unless rejected.empty?
        raise Putpaws::ConfigError,
          "run:#{name} does not take #{rejected.map{|k| "#{k}="}.join(' ')} (the script decides them). " +
          "Use ecs:run for a different launch."
      end
      check_unknown!
      LaunchRequest.overrides(params).reject{|field, _| %i[target network].include?(field)}
    end

    # Values of the script parameters: {param name => string}, defaults
    # included. Parameters with neither a value nor a default are left out,
    # so the task can tell "not given" from an empty string.
    def param_values
      missing = script.params.select{|p| p.required? && !given_param?(p.name)}
      unless missing.empty?
        raise Putpaws::ConfigError,
          "run:#{name} needs #{missing.map{|p| "#{p.name}="}.join(' ')}\n" +
          missing.map{|p| "  #{p.summary}#{p.description ? "  #{p.description}" : ''}"}.join("\n")
      end
      script.params.each_with_object({}) do |param, values|
        if given_param?(param.name)
          values[param.name] = param.cast(params[param.name], context: "run:#{name} #{param.name}=#{params[param.name]}")
        elsif param.default
          values[param.name] = param.default
        end
      end
    end

    # The parameter values as the env of the task.
    def param_env
      param_values.map{|name, value| [script.param(name).env, value]}.to_h
    end

    # Parameter values apply over the script; command-line overrides
    # (env= included) over them.
    def resolve
      cli = overrides
      env = param_env
      script.resolve(env.empty? ? {} : {env: env}, cli)
    end

    def labels
      {
        started_by: present?('started_by') ? params['started_by'].strip : script.started_by,
        group: present?('group') ? params['group'].strip : script.group,
      }
    end

    def wait?
      return script.wait? unless present?('wait')
      !FALSE_WORDS.include?(params['wait'].strip.downcase)
    end

    def dry?
      present?('dry')
    end

    def confirm?
      script.confirm? && !present?('yes')
    end

    private

    def present?(key)
      !params[key].to_s.strip.empty?
    end

    def given_param?(key)
      given.include?(key) && !params[key].nil?
    end

    # A typo in a parameter name would otherwise run the script without it.
    def check_unknown!
      known = Putpaws::ScriptConfig::RESERVED_PARAMS + script.params.map(&:name)
      unknown = given - known
      return if unknown.empty?
      takes = script.params.empty? ? 'no parameters of its own' : "#{script.params.map{|p| "#{p.name}="}.join(' ')}"
      raise Putpaws::ConfigError,
        "run:#{name} does not take #{unknown.map{|k| "#{k}="}.join(' ')} (it takes #{takes})"
    end
  end
end
