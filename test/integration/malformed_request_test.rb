require "test_helper"

# A broken request body is the client's fault: a plain 400, never a 500.
# Before MalformedRequestGuard, Rack::MethodOverride raised on a broken
# multipart POST above Rails' exception handling, so Puma answered 500 and
# Sentry logged an app error (PHARMA-DASHBOARD-3).
class MalformedRequestTest < ActionDispatch::IntegrationTest
  BROKEN_MULTIPART = { "CONTENT_TYPE" => "multipart/form-data; boundary=----abc" }.freeze
  NO_BOUNDARY_BODY = "x" * 20_000 # more than Rack's 16 KB boundary search limit

  test "a POST whose multipart body has no boundary gets 400" do
    post "/users/sign_in", headers: BROKEN_MULTIPART, params: NO_BOUNDARY_BODY
    assert_response :bad_request
    assert_equal "Bad request\n", response.body
  end

  test "the same broken POST to the dashboard subdomain gets 400, not a crash" do
    post "http://dashboard.pharmatransport.org/", headers: BROKEN_MULTIPART, params: NO_BOUNDARY_BODY
    assert_response :bad_request
  end

  test "a broken multipart PATCH also gets 400 (Rails' own handling turned it into a 500)" do
    patch "/users", headers: BROKEN_MULTIPART, params: NO_BOUNDARY_BODY
    assert_response :bad_request
  end

  test "a well-formed multipart POST still reaches the app with its fields" do
    file = Rack::Test::UploadedFile.new(StringIO.new("hello"), "text/plain", original_filename: "note.txt")
    post "/users/sign_in", params: { user: { email: "multipart-probe@example.com", password: "wrong" }, note: file }
    assert_match %r{\Amultipart/form-data; boundary=}, request.content_type
    assert_not_equal 400, response.status
    assert_includes response.body, "multipart-probe@example.com"
  end

  test "the guard sits directly before Rack::MethodOverride" do
    stack = Rails.application.middleware.map(&:klass)
    assert_equal stack.index(Rack::MethodOverride) - 1, stack.index(MalformedRequestGuard)
  end
end
