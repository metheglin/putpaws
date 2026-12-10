require 'putpaws/config_file'

# A parameter of a script (`params` in scripts.json). The value given on the
# command line as `<name>=<value>` reaches the task as an environment
# variable, never inside the command, so no value can break the command.
#
#   "user_id": { "env": "USER_ID", "type": "integer", "required": true },
#   "batch":   { "type": "integer", "default": 500 },
#   "dry_run": { "type": "boolean", "default": true },
#   "channel": { "enum": ["mail", "slack"], "default": "mail" }
#
# Command-line values and environment variables are always strings, so
# `type` is a check of the form of the value, not a conversion.
class Putpaws::ScriptParam
  KEYS = %i[env type enum required default description]
  TYPES = %w[string integer number boolean]
  NAME_PATTERN = /\A[A-Za-z][A-Za-z0-9_]*\z/
  ENV_PATTERN = /\A[A-Za-z_][A-Za-z0-9_]*\z/
  TRUE_WORDS = %w[true 1 yes on]
  FALSE_WORDS = %w[false 0 no off]
  FORMATS = {
    'integer' => /\A-?\d+\z/,
    'number' => /\A-?\d+(\.\d+)?\z/,
  }

  attr_reader :name, :env, :type, :enum, :default, :description

  def initialize(name, spec, context:)
    @name = name.to_s
    context = "#{context}: param `#{@name}`"
    unless @name.match?(NAME_PATTERN)
      raise Putpaws::ConfigError, "#{context}: invalid name (letters, numbers and `_`, starting with a letter)"
    end
    raise Putpaws::ConfigError, "#{context} must be a JSON object" unless spec.is_a?(Hash)
    unknown = spec.keys - KEYS
    unless unknown.empty?
      raise Putpaws::ConfigError,
        "#{context} has unknown #{unknown.map{|k| "`#{k}`"}.join(', ')}. Available: #{KEYS.join(', ')}"
    end

    @env = spec.key?(:env) ? spec[:env] : @name.upcase
    unless @env.is_a?(String) && @env.match?(ENV_PATTERN)
      raise Putpaws::ConfigError, "#{context}: `env` must be an environment variable name: #{@env.inspect}"
    end
    @type = spec.key?(:type) ? spec[:type] : 'string'
    unless TYPES.include?(@type)
      raise Putpaws::ConfigError, "#{context}: `type` must be one of #{TYPES.join(' / ')}: #{@type.inspect}"
    end
    @required = spec[:required]
    unless [nil, true, false].include?(@required)
      raise Putpaws::ConfigError, "#{context}: `required` must be true or false"
    end
    @description = spec[:description]
    unless @description.nil? || @description.is_a?(String)
      raise Putpaws::ConfigError, "#{context}: `description` must be a string"
    end

    @enum = nil
    if spec.key?(:enum)
      values = spec[:enum]
      unless values.is_a?(Array) && !values.empty? && values.all?{|v| scalar?(v)}
        raise Putpaws::ConfigError, "#{context}: `enum` must be a non-empty array of strings / numbers"
      end
      @enum = values.map{|v| check_type(v.to_s, context: "#{context}: `enum`")}.uniq
    end

    @default = nil
    if spec.key?(:default) && !spec[:default].nil?
      if required?
        raise Putpaws::ConfigError, "#{context} has both `required` and `default`; a default makes it optional"
      end
      unless scalar?(spec[:default])
        raise Putpaws::ConfigError, "#{context}: `default` must be a string, a number or true / false"
      end
      @default = cast(spec[:default].to_s, context: "#{context}: `default`")
    end
  end

  def required?
    @required == true
  end

  # The value to pass to the task, as a string. Raises when it does not fit.
  def cast(value, context: "#{name}=#{value}")
    value = check_type(value.to_s, context: context)
    if enum && !enum.include?(value)
      raise Putpaws::ConfigError, "#{context}: must be one of #{enum.join(' / ')}"
    end
    value
  end

  # One line for listings: "user_id (USER_ID, integer, required)".
  def summary
    notes = [env, (type unless type == 'string')]
    notes << "one of #{enum.join('/')}" if enum
    notes << 'required' if required?
    notes << "default: #{default}" if default
    "#{name} (#{notes.compact.join(', ')})"
  end

  private

  def scalar?(value)
    value.is_a?(String) || value.is_a?(Numeric) || value == true || value == false
  end

  def check_type(value, context:)
    case type
    when 'boolean'
      word = value.strip.downcase
      return 'true' if TRUE_WORDS.include?(word)
      return 'false' if FALSE_WORDS.include?(word)
      raise Putpaws::ConfigError, "#{context}: must be true or false: #{value.inspect}"
    when 'integer', 'number'
      return value.strip if value.strip.match?(FORMATS[type])
      raise Putpaws::ConfigError, "#{context}: must be #{type == 'integer' ? 'an integer' : 'a number'}: #{value.inspect}"
    else
      value
    end
  end
end
