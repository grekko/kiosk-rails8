require "json"
require "net/http"
require "open3"
require "optparse"
require "uri"
require "zlib"

# The engine of bin/*-api, an app's JSON API from the command line for a Claude Session. The same file in every app,
# copied from the Blueprint rails-nas-app: change it there, never here. The app's own part (address, commands,
# options, lines for --help) is its bin/*-api file.
#
#   address  APP_API_URL, else the app's url
#   token    APP_API_TOKEN, else the login app-api-token (~/.claude/skills/access/login read); with APP_API_URL
#            set, only the first, so the real token goes to no other address
#
# Prints JSON; exit 0 on 2xx, else 1 with the status and the errors on stderr. Standard library only, so it runs from
# a worktree. It never prints the token, nor a URL's query, which can hold a search's terms.
class ApiCli
  # path      under /api/v1; a `:name` in it, one at most, is the command's argument
  # options   flags whose values go into a GET's query, else into the JSON body, so none is in a URL
  # fields    values always sent, over an option of the same name; two commands on one endpoint differ by them
  # body      the example --help shows for --json, which the command then needs; excludes options and fields
  # files     uploads, each a flag: { field: "name it is sent under" }, as the local name is nobody's business
  # download  the content type of an answer that isn't JSON; the command then needs --output
  # confirm   true when the step can't be undone: refused without --confirm. A step that only sometimes can't be
  #           undone is two commands, one of them marked.
  Command = Data.define(:verb, :path, :help, :options, :fields, :body, :files, :download, :confirm) do
    def initialize(verb:, path:, help:, options: [], fields: {}, body: nil, files: {}, download: nil, confirm: false) = super
    def argument = path[/:(\w+)/, 1]&.to_sym
    def flags = files.keys + options
  end

  VERBS = { get: Net::HTTP::Get, post: Net::HTTP::Post, patch: Net::HTTP::Patch, delete: Net::HTTP::Delete }.freeze
  OWN_FLAGS = %i[json output confirm help].freeze
  NO_ANSWER = [ SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError,
                Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, Zlib::Error ].freeze

  # ApiCli.get("/days/:date", "one day"), .post, .patch and .delete
  VERBS.each_key do |verb|
    define_singleton_method(verb) { |path, help, **rest| Command.new(verb:, path:, help:, **rest) }
  end

  attr_reader :commands

  # options    { name: "help" }, each a flag of the same name (--due-from for due_from)
  # switches   the options that take no value
  # arguments  { name: /pattern/ } for a path's `:name` that isn't a number
  # about      a paragraph for --help above the commands; notes: one below the options
  def initialize(app:, url:, commands:, options: {}, switches: [], arguments: {}, about: nil, notes: nil)
    @app, @url, @commands, @options, @switches, @arguments, @about, @notes = app, url, commands, options, switches, arguments, about, notes
    @script = "bin/#{app}-api"
    @keychain_item = "#{app}-api-token"
    @url_variable, @token_variable = %w[URL TOKEN].map { "#{app.upcase.tr("-", "_")}_API_#{it}" }
    check_commands
  end

  def run(argv)
    command, request, output = parse(argv)
    secret = token
    warn "Target: #{base_url} (#{@url_variable})" if ENV.key?(@url_variable)
    response = call(request, secret)
    return failed(response, request) unless response.is_a?(Net::HTTPSuccess)

    command.download ? save(response, command.download, output) : print_json(response)
  end

  # Set but empty is a mistake (an unset variable in the call), not a wish for production.
  def base_url
    return @url unless ENV.key?(@url_variable)

    url = ENV[@url_variable]
    return url.chomp("/") if URI.parse(url).then { it.is_a?(URI::HTTP) && !it.host.to_s.empty? }

    abort bad_url
  rescue URI::InvalidURIError
    abort bad_url
  end

  # The login, not the credentials: a worktree has no master.key. Its token opens everything in the app, so it
  # goes to the default address only.
  def token
    token = ENV[@token_variable].to_s
    return token unless token.empty?
    abort "#{@url_variable} is set: set #{@token_variable} too, the login's token only goes to #{@url}." if ENV.key?(@url_variable)

    # `HOME` finds the command, so a test puts a stand-in under a temporary HOME
    token, reason, status = Open3.capture3(File.join(Dir.home, ".claude/skills/access/login"), "read", @keychain_item)
    # login's own line never holds a value. Beside a value it says that the vault has signed this Mac out
    return token.chomp.tap { $stderr.print reason } if status.success?

    fail!("#{reason.strip}\nSet #{@token_variable}, or add the login (docs/api.md).")
  rescue SystemCallError # no ~/.claude/skills/access/login: Claude Knowledge's skills aren't linked here
    fail!("No login command here: set #{@token_variable}.")
  end

  def usage
    [ <<~HEAD, @about, @commands.map { |name, command| command_usage(name, command) }.join("\n"), <<~OPTIONS, @notes, <<~TAIL ].compact.map(&:chomp).join("\n\n")
      Usage: #{@script} COMMAND [ARGUMENT] [options]

      Reading is free. Every write in production needs the Main Operator's request for that change (CLAUDE.md).
      A command marked CAN'T BE UNDONE is refused without --confirm: add it only when the Main Operator asked
      for exactly that step.
    HEAD
      Options:
      #{option_lines.map { |flag, help| "  #{flag.ljust(24)} #{help}" }.join("\n")}
    OPTIONS
      #{@url_variable} and #{@token_variable}, when set, replace #{@url} and the login
      #{@keychain_item}. A local server needs both: the login's token goes to no other address.
    TAIL
  end

  private

  def check_commands
    @commands.each do |name, command|
      unknown = command.flags - @options.keys
      raise ArgumentError, "#{name}: no help for #{unknown.join(", ")} in options" if unknown.any?
      raise ArgumentError, "#{name}: a body excludes options, fields and files" if command.body && (command.flags.any? || command.fields.any?)
      raise ArgumentError, "#{name}: a path takes one argument" if command.path.count(":") > 1
    end
    taken = @options.keys & OWN_FLAGS
    raise ArgumentError, "options: #{taken.join(", ")} is the engine's own" if taken.any?
  end

  def flag(option) = "--#{option.to_s.tr("_", "-")}"

  def command_usage(name, command)
    call = [ name, command.argument&.upcase, *command.flags.map { "[#{flag(it)}]" }, ("--json FILE|-" if command.body),
             ("--output FILE" if command.download), ("--confirm" if command.confirm) ].compact.join(" ")
    [ "  #{call}", "      #{"CAN'T BE UNDONE: " if command.confirm}#{command.help}", *("      #{command.body}" if command.body) ].join("\n")
  end

  def option_lines
    lines = @options.transform_keys { flag(it) }
    lines["--json FILE|-"] = "the body, from a file or stdin; a field left out stays, null clears it"
    lines["-o, --output FILE"] = "where the download is saved" if @commands.each_value.any?(&:download)
    lines["--confirm"] = "the Main Operator asked for exactly this step, which can't be undone"
    lines
  end

  def bad_url = "#{@url_variable} isn't an address with http:// or https://."

  def fail!(message) = abort("#{message}\n#{@script} --help lists the commands.")

  # Always UTF-8, whatever the locale says; nil when it isn't
  def utf8(text) = text.dup.force_encoding(Encoding::UTF_8).then { it if it.valid_encoding? }

  # The command, its request (complete but for the token) and the file for a download
  def parse(argv)
    argv = argv.map { utf8(it) or fail!("An argument isn't valid UTF-8.") }
    given = {}
    own = {}
    words = option_parser(given, own).parse(argv)

    name, argument, *more = words
    fail!("Missing command.") unless name
    command = @commands[name] or fail!("Unknown command: #{name}")
    check_argument(name, command, argument, more)
    check_flags(name, command, given, own)

    [ command, build(command, argument, given, own[:json] && JSON.parse(utf8(own[:json]) || raise(JSON::ParserError))), own[:output] ]
  rescue JSON::ParserError
    fail!("--json isn't valid JSON.")
  rescue JSON::GeneratorError # 1e999 parses to Infinity, which JSON can't send
    fail!("--json has a number too large to send.")
  rescue OptionParser::ParseError, SystemCallError => e
    fail!(e.message)
  end

  def option_parser(given, own)
    OptionParser.new do |o|
      @options.each_key do |name|
        @switches.include?(name) ? o.on(flag(name)) { given[name] = true } : o.on("#{flag(name)} VALUE") { given[name] = it }
      end
      o.on("--json FILE") { own[:json] = it == "-" ? $stdin.binmode.read : File.binread(it) }
      o.on("-o", "--output FILE") { own[:output] = it }
      o.on("--confirm") { own[:confirm] = true }
      o.on("-h", "--help") { puts usage; exit }
      o.require_exact = true
    end
  end

  def check_argument(name, command, argument, more)
    if command.argument
      pattern = @arguments.fetch(command.argument, /\d+/)
      fail!("#{name} needs the #{command.argument.upcase}.") unless argument.to_s.match?(/\A(?:#{pattern})\z/)
    end
    fail!("#{name} takes no more arguments.") if more.any? || (argument && !command.argument)
  end

  def check_flags(name, command, given, own)
    strange = given.keys - command.flags
    strange << :confirm if own[:confirm] && !command.confirm
    strange << :output if own[:output] && !command.download
    fail!("#{name} doesn't take #{strange.map { flag(it) }.join(", ")}.") if strange.any?
    fail!(command.body ? "#{name} needs --json." : "#{name} takes no --json.") if command.body.nil? != own[:json].nil?
    fail!("#{name} needs --output.") if command.download && !own[:output]
    return if own[:confirm] || !command.confirm

    fail!("#{name} can't be undone: add --confirm only when the Main Operator asked for exactly this step. Nothing was sent.")
  end

  def build(command, argument, given, body)
    uri = URI("#{base_url}/api/v1#{command.path.sub(/:\w+/, argument.to_s)}")
    values = given.slice(*command.options).merge(command.fields)
    uri.query = URI.encode_www_form(values) if command.verb == :get && values.any?
    request = VERBS.fetch(command.verb).new(uri)
    if command.files.any?
      files = given.slice(*command.files.keys).map { |field, path| [ field.to_s, File.open(path, "rb"), { filename: command.files[field] } ] }
      request.set_form(values.map { |field, value| [ field.to_s, value.to_s ] } + files, "multipart/form-data")
    elsif body || (command.verb != :get && values.any?)
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(body || values)
    end
    request["Accept"] = command.download || "application/json"
    request
  end

  # Never tried again: once sent, a write may have gone through although no answer came.
  def call(request, token)
    request["Authorization"] = "Bearer #{token}"
    uri = request.uri
    sent = false
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 10, read_timeout: 120, max_retries: 0) do |http|
      sent = true
      http.request(request)
    end
  rescue *NO_ANSWER => e
    abort [ "No answer from #{uri.host}:#{uri.port} (#{e.class}).", (maybe_written(request) if sent) ].compact.join(" ")
  end

  def maybe_written(request) = ("The write may have gone through: check before you repeat it." unless request.method == "GET")

  def pretty(body)
    JSON.pretty_generate(JSON.parse(body))
  rescue JSON::JSONError
    nil
  end

  def print_json(response)
    body = response.body.to_s
    json = pretty(body)
    abort "HTTP #{response.code}, but the answer isn't JSON." unless json || body.empty?
    puts json || %({"status": #{response.code}})
  end

  def save(response, type, file)
    abort "HTTP #{response.code}, but the answer isn't #{type}." unless response.content_type == type
    File.binwrite(file, response.body)
    puts JSON.generate(saved: file, bytes: response.body.bytesize)
  rescue SystemCallError => e
    abort "Not saved: #{e.message}"
  end

  # A 5xx that isn't JSON is a gateway's, such as Cloudflare's when the app takes too long: the app may still be at it.
  def failed(response, request)
    body = response.body.to_s
    json = pretty(body)
    warn "HTTP #{response.code}"
    warn json || body unless body.empty?
    hint = maybe_written(request) if response.is_a?(Net::HTTPServerError) && !json
    warn hint if hint
    exit 1
  end
end
