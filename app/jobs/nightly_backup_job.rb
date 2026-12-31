# 2am Arizona (config/recurring.yml), or "Back up now" on /ops: a locked copy
# of the database to R2, which is then downloaded again and checked. Old
# copies are only dropped after that, so a bad backup never replaces good ones.
class NightlyBackupJob < ApplicationJob
  queue_as :default

  def perform
    return unless BackupStore.configured?

    run = BackupRun.create!
    bytes, rows = DatabaseBackup.dump
    key = "#{BackupStore::PREFIX}pharma-#{Time.current.utc.strftime("%Y-%m-%d-%H%M%S")}.ptbackup"
    BackupStore.upload(key, bytes)
    DatabaseBackup.verify!(BackupStore.download(key), rows: rows)
    run.update!(key: key, bytes: bytes.bytesize, rows: rows, finished_at: Time.current)

    BackupStore.prune!
    BackupRun.where(created_at: ...90.days.ago).delete_all
  rescue StandardError => error
    run&.update(error: "#{error.class}: #{error.message}".truncate(1000))
    OpsMailer.backup_failed(error.message.truncate(300)).deliver_later
    raise
  end
end
