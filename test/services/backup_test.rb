require "test_helper"
require "support/fake_bucket"

class BackupTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  SETTINGS = { "R2_BUCKET" => "b", "R2_ENDPOINT" => "https://r2.test", "R2_ACCESS_KEY_ID" => "a",
               "R2_SECRET_ACCESS_KEY" => "s", "BACKUP_KEY" => "k" * 40 }.freeze
  # Every byte there is, so nothing survives by luck.
  PDF = ("%PDF-1.4\n".b + (0..255).to_a.pack("C*") * 3).freeze

  setup do
    @old = SETTINGS.keys.index_with { |name| ENV[name] }
    ENV.update(SETTINGS)
    @bucket = FakeBucket.new
    @org = Organization.create!(name: "Main Street Rx")
    @user = User.create!(email: "owner@example.com", password: "password123!", organization: @org, role: "admin",
      confirmed_at: Time.current, otp_secret: "JBSWY3DPEHPK3PXP")
    @vehicle = Vehicle.create!(name: "Van 1", organization: @org)
    @batch = Batch.create!(organization: @org, vehicle: @vehicle, lot_number: "LOT-1", temperature_celsius: 4.35)
    @report = ComplianceReport.create!(batch: @batch, organization: @org, generated_by: @user, version: 1,
      content_hash: Digest::SHA256.hexdigest(PDF), pdf_data: PDF)
    # Straight into the tables: arrays, nested JSON, microseconds, odd floats.
    now = Time.current
    WebhookEndpoint.insert_all!([ { organization_id: @org.id, url: "https://example.com/hook", signing_secret: "s",
      subscribed_events: [ "a,b", "it's \"quoted\"" ], created_at: now, updated_at: now } ])
    Telemetry.insert_all!([ 0.1 + 0.2, -40.0, Float::NAN ].map do |temp|
      { vehicle_id: @vehicle.id, batch_id: @batch.id, temp: temp, lat: 33.415184, lng: -111.831472, recorded_at: now, created_at: now, updated_at: now }
    end)
    DscsaAssessment.connection.execute(<<~SQL)
      INSERT INTO dscsa_assessments (token, answers, score, created_at, updated_at)
      VALUES ('tok', '{"a": [1, "two", null], "b": {"c": true}}', 40, '2026-12-01 10:00:00.123456', now())
    SQL
  end

  teardown { @old.each { |name, value| ENV[name] = value } }

  def back_up
    BackupStore.stub(:client, @bucket) { NightlyBackupJob.perform_now }
    BackupRun.order(:id).last
  end

  # As Postgres itself writes them, so types, times and bytes all count.
  def contents
    DatabaseBackup.tables.index_with do |table|
      ActiveRecord::Base.connection.select_values("SELECT t::text FROM #{table} t ORDER BY 1")
    end
  end

  test "backs up, checks and restores everything exactly" do
    before = contents
    run = back_up
    assert run.finished_at
    assert_equal before.values.sum(&:size), run.rows
    stored = @bucket.objects.values.join
    [ "Main Street Rx", "owner@example.com", "%PDF", "JBSWY3DPEHPK3PXP" ].each { |text| assert_not_includes stored, text }

    bytes = @bucket.objects[run.key]
    error = assert_raises(DatabaseBackup::Error) { DatabaseBackup.restore!(bytes) }
    assert_match "already has data", error.message

    @org.update!(name: "Changed since")
    ComplianceReport.delete_all
    assert_equal run.rows, DatabaseBackup.restore!(bytes, force: true)

    # Identical, except users.otp_secret, which gets fresh ciphertext.
    assert_equal before.except("users"), contents.except("users")
    assert_equal PDF, ComplianceReport.find(@report.id).pdf_data.b
    restored = User.find(@user.id)
    assert_equal "JBSWY3DPEHPK3PXP", restored.otp_secret
    assert restored.valid_password?("password123!")
    raw = User.connection.select_value("SELECT otp_secret FROM users WHERE id = #{@user.id}")
    assert_not_includes raw, "JBSWY3DPEHPK3PXP"
    assert_operator Organization.create!(name: "After restore").id, :>, @org.id
  end

  test "every table is backed up, apart from jobs, caches and bookkeeping" do
    skipped = ActiveRecord::Base.connection.tables - DatabaseBackup.tables
    assert_empty skipped.grep_v(/\A(solid_(queue|cache|cable)_.*|schema_migrations|ar_internal_metadata|backup_runs)\z/)
    assert_includes DatabaseBackup.tables, "custody_logs"
  end

  test "every model with encrypted columns is covered" do
    Rails.application.eager_load!
    encrypted = ApplicationRecord.descendants.select { |model| model.encrypted_attributes.present? }
    assert_equal DatabaseBackup::ENCRYPTED_MODELS, encrypted.to_h { |model| [ model.table_name, model.name ] }
  end

  test "old backups go after 30 days, but only once a new one has worked" do
    first = back_up.key
    @bucket.damage = ->(data) { data[0..-5] }
    travel 31.days do
      assert_enqueued_jobs(1, only: ApplicationMailDeliveryJob) { assert_raises(BackupCipher::Error) { back_up } }
      failed = BackupRun.order(:id).last
      assert_match "couldn't open it", failed.error
      assert_nil failed.finished_at
      assert_includes @bucket.keys("backups/"), first
      assert_not BackupStore.current?

      @bucket.damage = nil
    end
    travel 32.days do
      run = back_up
      assert_not_includes @bucket.keys("backups/"), first
      assert_includes @bucket.keys("backups/"), run.key
      assert BackupStore.current?
    end
  end

  test "a backup with missing rows doesn't pass" do
    bytes, rows = DatabaseBackup.dump
    assert_equal rows, DatabaseBackup.verify!(bytes, rows: rows)
    assert_raises(DatabaseBackup::Error) { DatabaseBackup.verify!(bytes, rows: rows + 1) }
  end

  test "the wrong key opens nothing" do
    bytes, = DatabaseBackup.dump
    ENV["BACKUP_KEY"] = "x" * 40
    assert_raises(BackupCipher::Error) { DatabaseBackup.restore!(bytes, force: true) }
    assert_equal "Main Street Rx", @org.reload.name
  end

  test "setup problems are named without showing values" do
    assert_empty BackupStore.setup_problems(SETTINGS)
    assert_equal [ "BACKUP_KEY is 20 characters and needs at least 32" ], BackupStore.setup_problems(SETTINGS.merge("BACKUP_KEY" => "z" * 20))
    assert_match "nothing after it", BackupStore.setup_problems(SETTINGS.merge("R2_ENDPOINT" => "https://r2.test/b")).sole
    assert_equal 5, BackupStore.setup_problems({}).size
  end

  test "does nothing until set up" do
    ENV["BACKUP_KEY"] = nil
    assert_no_difference("BackupRun.count") { NightlyBackupJob.perform_now }
  end

  test "the real storage client loads with these settings" do
    assert_equal "auto", BackupStore.client.config.region
  end

  test "runs at 2am Phoenix in production" do
    task = YAML.load_file(Rails.root.join("config/recurring.yml")).dig("production", "nightly_backup")
    assert_equal "NightlyBackupJob", task["class"]
    assert_equal "0 2 * * * America/Phoenix", Fugit.parse(task["schedule"]).to_cron_s
  end

  test "the failure email says what happened" do
    mail = OpsMailer.backup_failed("Access Denied")
    assert_match "Access Denied", mail.body.to_s
    assert_match "/ops", mail.body.to_s
  end
end
