require "test_helper"

# Capybara 3.40 (latest) resets a Chrome session with
#   Storage.clearDataForOrigin(origin: "*")
# and current Chrome rejects "*" ("invalid argument: * is not a valid URL"),
# which errors every system test in teardown. When that exact call fails,
# clear cookies for every origin and storage for the app's own origin,
# which is what the wildcard used to do for us. Remove once Capybara ships
# a fix.
module ChromeWildcardStorageClear
  def execute_cdp(cmd, params = {})
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError
    raise unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

    super("Network.clearBrowserCookies")
    origin = Capybara.current_session.server&.base_url
    super(cmd, params.merge(origin: origin)) if origin
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeWildcardStorageClear)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ] do |options|
    options.add_argument("--no-sandbox")
    options.add_argument("--disable-dev-shm-usage")
  end

  # Chrome's CDP layer intermittently raises
  #   Selenium::WebDriver::Error::UnknownError:
  #     "Node with given id does not belong to the document"
  # when Capybara reads an element's text while a Turbo navigation is
  # detaching that node. It is not in Capybara's own retry list (it's an
  # UnknownError, not a StaleElementReferenceError), so it surfaces as a
  # hard failure even though re-checking a moment later always passes.
  # Rather than sprinkle `visible: :all` on individual selectors (which
  # only dodges the text read), retry the whole assertion once.
  TRANSIENT_NODE_ERROR = "Node with given id does not belong to the document".freeze

  %i[assert_selector assert_no_selector assert_text assert_no_text].each do |matcher|
    define_method(matcher) do |*args, **kwargs, &block|
      super(*args, **kwargs, &block)
    rescue Selenium::WebDriver::Error::UnknownError => e
      raise unless e.message.include?(TRANSIENT_NODE_ERROR)

      sleep 0.15
      super(*args, **kwargs, &block)
    end
  end
end
