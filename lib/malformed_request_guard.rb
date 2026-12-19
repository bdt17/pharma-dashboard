# Answers a malformed form or multipart request body with 400 instead of a crash.
#
# A broken multipart body (no boundary in the first 16 KB, a boundary that's
# too long, too many parts) makes Rack raise an error that includes
# Rack::BadRequest. Rails never turned that into a 400:
#   - On a POST, Rack::MethodOverride parses the body (looking for a
#     `_method` field) above Rails' exception handling, so Puma answered
#     with a bare 500 and Sentry logged an app error (PHARMA-DASHBOARD-3,
#     Dec 2026: a POST to dashboard.<domain>/).
#   - On a PUT/PATCH, Rails catches it, but rendering the error page reads
#     the params again, raises again, and falls back to a 500.
#
# So this middleware parses any form body itself, first. If the body is
# broken, the client gets a plain 400 and the app never sees the request. If
# it's fine, Rack keeps the parsed result in the env and Rails reuses it, so
# nothing is parsed twice. Inserted directly before Rack::MethodOverride.
class MalformedRequestGuard
  RESPONSE = [ 400, { "content-type" => "text/plain", "cache-control" => "no-store" }.freeze,
               [ "Bad request\n" ].freeze ].freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    request = Rack::Request.new(env)
    request.POST if request.form_data? || request.parseable_data?
    @app.call(env)
  rescue Rack::BadRequest => e
    env["rack.errors"]&.puts("Bad request body: #{e.class}: #{e.message}")
    [ RESPONSE[0], RESPONSE[1].dup, RESPONSE[2] ]
  end
end
