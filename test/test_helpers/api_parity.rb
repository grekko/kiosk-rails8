# What the web UI offers, the JSON API and bin/*-api offer too. The same file in every app, copied from the Blueprint
# rails-nas-app: change it there, never here. The app's own part is test/integration/api_parity_test.rb, which
# includes this module and holds:
#
#   CLI         the app's ApiCli
#   ADR         glob of the document whose table names each exception with its reason
#   EXCEPTIONS  { "sessions#new" => "why it has no endpoint" }; a route without a controller goes by its path, "/revision"
#   TEMPORARY   the same for a gap that is about to close: its route may go without failing here
#   TWINS       { "invoice_emails#create" => "invoices#email" }: web action => API action, where the names differ;
#               a form follows what it submits
#
# An API action has its web twin's controller and action name (api/v1/days#update for days#update); a form (`new`,
# `edit`) counts as what it submits. The checks see routes only: a new field, filter or button on an existing route
# passes unnoticed, so compare those by hand.
module ApiParity
  extend ActiveSupport::Concern

  FORMS = { "new" => "create", "edit" => "update" }.freeze

  # Routes that Rails and its gems draw: no app has to name them.
  FRAMEWORK = {
    "rails/" => "the health check, the PWA files, Rails' own pages in development",
    "turbo/native/" => "turbo-rails' navigation for a native app",
    "active_storage/" => "the files themselves: the page that shows or takes one counts",
    "action_mailbox/" => "mail coming in, not the web UI"
  }.freeze

  included do
    test "every web route has an endpoint or a recorded exception" do
      missing = web_actions.reject { |action| action.start_with?(*FRAMEWORK.keys) || offered.include?(twin(action)) || excepted.key?(action) }

      assert_empty missing, "in the web UI, but neither in the API nor an exception (#{self.class::ADR})"
    end

    # A redirect leads to another route, which counts by itself.
    test "every route without a controller, such as a mounted app, is a recorded exception" do
      assert_empty uncontrolled_paths - excepted.keys, "mounted, so its pages are unseen here: record it as an exception by its path"
    end

    test "no exception and no twin outlives its route or its gap" do
      assert_empty self.class::EXCEPTIONS.keys - web_actions - uncontrolled_paths, "exceptions without a route"
      assert_empty excepted.keys.select { offered.include?(twin(it)) }, "exceptions that have an endpoint by now (a form: the action it submits)"
      assert_empty self.class::TWINS.keys - web_actions, "twins without a web route"
      assert_empty self.class::TWINS.values - offered, "twins without an endpoint"
    end

    test "every exception is in the ADR" do
      adr = Rails.root.glob(self.class::ADR).sole.read

      assert_empty excepted.keys.reject { adr.include?("`#{it}`") }, "missing in #{self.class::ADR}, each as `name` with its reason"
    end

    test "the CLI has a command for every endpoint, and none for another" do
      endpoints = internal_routes.reject { it.verb == "PUT" }.map { [ it.verb.downcase.to_sym, numbered(route_path(it).delete_prefix("/api/v1")) ] }
      commands = self.class::CLI.commands.values.map { [ it.verb, numbered(it.path) ] }

      assert_includes endpoints, [ :get, "/ping" ]
      assert_empty endpoints - commands, "endpoints without a command"
      assert_empty commands - endpoints, "commands without an endpoint"
    end

    test "every DELETE is marked as a step that can't be undone" do
      assert_empty self.class::CLI.commands.select { |_name, command| command.verb == :delete && !command.confirm }.keys, "add confirm: true"
    end

    test "every endpoint answers a bare 401 without the internal token, and to the app's other tokens" do
      assert_empty other_tokens.select { |_name, token| token.blank? }.keys, "no token in the tests, so not tried here: set it in config/environments/test.rb or in this test's setup"

      internal_routes.each do |route|
        [ nil, "", *other_tokens.values.uniq ].each do |token|
          url = route_path(route).gsub(/:\w+/, "1")
          process route.verb.downcase.to_sym, url, headers: token ? { "HTTP_AUTHORIZATION" => "Bearer #{token}" } : {}

          assert_response :unauthorized, "#{route.verb} #{url} with #{token.inspect}"
          assert_empty response.body
          assert_nil response.headers["WWW-Authenticate"]
        end
      end
    end
  end

  private

  def drawn_routes = Rails.application.routes.routes.reject(&:internal)

  def controlled_routes = drawn_routes.select { it.defaults[:controller] }

  def route_action(route) = route.defaults.values_at(:controller, :action).join("#")

  def route_path(route) = route.path.spec.to_s.delete_suffix("(.:format)")

  def web_actions
    controlled_routes.reject { it.defaults[:controller].start_with?("api/") }.map { route_action(it) }.uniq
  end

  def uncontrolled_paths
    (drawn_routes - controlled_routes).reject { it.app.app.is_a?(ActionDispatch::Routing::Redirect) }.map { route_path(it) }
  end

  def api_controllers
    controlled_routes.map { it.defaults[:controller] }.uniq.grep(%r{\Aapi/}).to_h { [ it, "#{it}_controller".camelize.constantize ] }
  end

  # The internal token's endpoints: strictly below InternalController, which leaves out the widget and every other
  # client with a token of its own, and a catch-all route to InternalController's own 404.
  def internal_routes
    controllers = api_controllers.select { |_name, controller| controller < Api::InternalController }
    controlled_routes.select { controllers.key?(it.defaults[:controller]) }
  end

  # Controller name => its token
  def other_tokens
    api_controllers.values.reject { it <= Api::InternalController }.to_h { [ it.name, it.new.send(:expected_token) ] }
  end

  def offered = internal_routes.map { route_action(it).delete_prefix("api/v1/") }

  def excepted = self.class::EXCEPTIONS.merge(self.class::TEMPORARY)

  def twin(action)
    controller, name = action.split("#")
    submitted = "#{controller}##{FORMS.fetch(name, name)}"
    self.class::TWINS[action] || self.class::TWINS.fetch(submitted, submitted)
  end

  # :cost_id in a nested route and :id name the same record
  def numbered(path) = path.gsub(/:\w+_id\b/, ":id")
end
