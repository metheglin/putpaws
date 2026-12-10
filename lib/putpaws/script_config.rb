require 'putpaws/config_file'
require 'putpaws/launch_config'
require 'putpaws/launch_resolver'
require 'putpaws/script_param'

# A script (.putpaws/<environment>/scripts.json): an ecs:run you repeat,
# saved under a name and started as `putpaws <environment> run:<name>`.
#
#   "migrate": {
#     "description": "DB migration",
#     "launch": "app",
#     "command": "bin/rails db:migrate",
#     "wait": true,
#     "confirm": true
#   },
#   "notify-user": {
#     "launch": "app",
#     "command": ["bin/rails", "runner", "User.find(ENV['USER_ID']).notify!"],
#     "params": {"user_id": {"env": "USER_ID", "type": "integer", "required": true}}
#   }
#
# Like a schedule, a script names a launch of the same environment and may
# override its fields (command / env / cpu ...). On top of that it holds how
# the run behaves: wait / started_by / group / confirm, and the parameters
# it takes (Putpaws::ScriptParam), passed to the task as environment variables.
class Putpaws::ScriptConfig
  FILENAME = 'scripts.json'
  OVERRIDE_FIELDS = Putpaws::LaunchConfig::FIELDS - %i[target network]
  BOOLEAN_KEYS = %i[wait confirm]
  STRING_KEYS = %i[description started_by group]
  OPTION_KEYS = BOOLEAN_KEYS + STRING_KEYS
  DEFAULT_STARTED_BY = 'putpaws-run'
  # Parameters run:<name> itself reads (see Putpaws::Ecs::ScriptRequest).
  # A script parameter cannot take one of these names.
  RESERVED_PARAMS = %w[
    cmd container cpu memory env ephemeral_storage task_role capacity_provider
    started_by group wait dry yes
    launch target network save
  ]

  attr_reader :application, :name, :launch, :overrides, :options, :params

  def self.path(application)
    application.dir.join(FILENAME)
  end

  def self.load(application)
    Putpaws::ConfigFile.read(path(application))
  end

  def self.all(application)
    load(application).map{|name, data| new(application: application, name: name, data: data)}
  end

  def self.names(application)
    load(application).keys.map(&:to_s)
  end

  def self.find(application, name)
    data = load(application)[name.to_sym]
    return nil unless data
    new(application: application, name: name, data: data)
  end

  def self.find!(application, name)
    find(application, name) or raise Putpaws::ConfigError,
      "Script not found: #{name} (#{path(application)})\n" +
      "Available: #{names(application).empty? ? '(none)' : names(application).join(', ')}"
  end

  def initialize(application:, name:, data:)
    @application = application
    @name = name.to_s
    context = "script `#{@name}` (#{self.class.path(application)})"
    unless @name.match?(Putpaws::LaunchConfig::NAME_PATTERN)
      raise Putpaws::ConfigError, "Invalid script name: #{@name} (letters, numbers, `-` and `_` only)"
    end
    raise Putpaws::ConfigError, "#{context} must be a JSON object" unless data.is_a?(Hash)

    data = data.dup
    @launch = data.delete(:launch)
    if Putpaws::LaunchConfig.blank?(@launch)
      raise Putpaws::ConfigError, "#{context} needs `launch` (a name in launch.json of the same environment)"
    end
    params = data.delete(:params)
    unknown = data.keys - OVERRIDE_FIELDS - OPTION_KEYS
    unless unknown.empty?
      raise Putpaws::ConfigError,
        "#{context} has unknown #{unknown.map{|k| "`#{k}`"}.join(', ')}.\n" +
        "A script holds `launch`, the launch fields #{OVERRIDE_FIELDS.join(' / ')}, #{OPTION_KEYS.join(' / ')} and params."
    end
    @params = build_params(params, context)
    @overrides = Putpaws::LaunchConfig.normalize(data.slice(*OVERRIDE_FIELDS), context: context)
    @options = normalize_options(data.slice(*OPTION_KEYS), context)
  end

  def description
    options[:description]
  end

  def wait?
    options[:wait] == true
  end

  def confirm?
    options[:confirm] == true
  end

  # How the started task is labeled on ECS. The group tells which script
  # started it, like the `service:` / `family:` groups ECS uses itself.
  def started_by
    options[:started_by] || DEFAULT_STARTED_BY
  end

  def group
    options[:group] || "#{DEFAULT_STARTED_BY}:#{name}"
  end

  def param(name)
    params.detect{|p| p.name == name.to_s}
  end

  def launch_config
    Putpaws::LaunchConfig.find!(application, launch)
  end

  # extra: layers applied over the script, in order (parameter values, then
  # the command-line overrides).
  def resolve(*extra)
    Putpaws::LaunchResolver.resolve(
      application: application,
      launch: launch_config,
      overrides: [overrides, *extra],
    )
  end

  private

  def build_params(params, context)
    return [] if params.nil?
    raise Putpaws::ConfigError, "#{context}: `params` must be a JSON object" unless params.is_a?(Hash)
    built = params.map{|name, spec| Putpaws::ScriptParam.new(name, spec, context: context)}
    reserved = built.map(&:name) & RESERVED_PARAMS
    unless reserved.empty?
      raise Putpaws::ConfigError,
        "#{context}: param #{reserved.map{|n| "`#{n}`"}.join(', ')} is a name run:<script> already takes. Choose another name."
    end
    built.group_by(&:env).each do |env, same|
      next if same.size == 1
      raise Putpaws::ConfigError, "#{context}: params #{same.map{|p| "`#{p.name}`"}.join(' and ')} set the same env `#{env}`"
    end
    built
  end

  def normalize_options(options, context)
    options.each_with_object({}) do |(key, value), result|
      next if value.nil?
      if BOOLEAN_KEYS.include?(key)
        unless value == true || value == false
          raise Putpaws::ConfigError, "#{context}: `#{key}` must be true or false"
        end
      elsif !value.is_a?(String) || value.strip.empty?
        raise Putpaws::ConfigError, "#{context}: `#{key}` must be a non-empty string"
      end
      result[key] = value.is_a?(String) ? value.strip : value
    end
  end
end
