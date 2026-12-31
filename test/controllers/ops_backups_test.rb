require "test_helper"

class OpsBackupsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  SETTINGS = { "R2_BUCKET" => "b", "R2_ENDPOINT" => "https://r2.test", "R2_ACCESS_KEY_ID" => "a",
               "R2_SECRET_ACCESS_KEY" => "s", "BACKUP_KEY" => "k" * 40, "OPERATOR_EMAILS" => "ops@example.com" }.freeze

  setup do
    @old = SETTINGS.keys.index_with { |name| ENV[name] }
    ENV.update(SETTINGS)
    org = Organization.create!(name: "Acme Pharma")
    @operator, @other = %w[ops@example.com someone@example.com].map do |email|
      User.create!(email: email, password: "password123!", organization: org, role: "admin", confirmed_at: Time.current)
    end
  end

  teardown { @old.each { |name, value| ENV[name] = value } }

  test "the operator backs up now and sees the results" do
    sign_in @operator
    assert_enqueued_with(job: NightlyBackupJob) { post ops_backup_url }
    run = BackupRun.create!
    assert_no_enqueued_jobs(only: NightlyBackupJob) { post ops_backup_url }
    assert_equal "A backup is already running.", flash[:notice]

    run.update!(finished_at: Time.current, bytes: 2048, rows: 12)
    get ops_url
    assert_select "form[action=?]", ops_backup_path
    assert_match "worked: opened and checked", response.body
    assert_match "12 rows, 2 KB", response.body

    BackupRun.create!(error: "Access Denied")
    get ops_url
    assert_match "failed: Access Denied", response.body
  end

  test "says what's missing, without showing values" do
    ENV["BACKUP_KEY"] = "z" * 20
    sign_in @operator
    get ops_url
    assert_match "BACKUP_KEY is 20 characters and needs at least 32", response.body
    assert_no_match "z" * 20, response.body
    assert_select "form[action=?]", ops_backup_path, count: 0
    assert_no_enqueued_jobs(only: NightlyBackupJob) { post ops_backup_url }
  end

  test "nobody else can start one" do
    sign_in @other
    assert_no_enqueued_jobs(only: NightlyBackupJob) { post ops_backup_url }
    assert_response :not_found
  end
end
