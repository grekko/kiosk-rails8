require "test_helper"
require "open3"
require "tmpdir"

# script/sync against made-up databases: `ssh` and `rsync` are stand-ins on PATH
# that run locally, the "NAS" is a folder in a temp dir.
class SyncScriptTest < ActiveSupport::TestCase
  setup do
    @dir = Dir.mktmpdir("sync-test")
    @nas = File.join(@dir, "nas")
    @bin = File.join(@dir, "bin")
    @storage = File.join(@dir, "app", "storage")
    FileUtils.mkdir_p([ @nas, @bin, @storage, File.join(@dir, "app", "script") ])
    FileUtils.cp Rails.root.join("script/sync"), File.join(@dir, "app", "script", "sync")

    File.write(File.join(@bin, "ssh"), "#!/bin/sh\nshift 3\nexec sh -c \"$*\"\n")
    File.write(File.join(@bin, "sudo"), "#!/bin/sh\nshift # -n\nexec \"$@\"\n")
    File.write(File.join(@bin, "rsync"), <<~SH)
      #!/bin/sh
      [ -z "$FAIL_RSYNC" ] || exit 23
      n=$#
      for a in "$@"; do
        case "$a" in -e) skip=1; continue ;; --rsync-path=*) continue ;; esac
        [ -z "$skip" ] || { skip=; continue; }
        set -- "$@" "${a#*:}"
      done
      shift $n
      exec /usr/bin/rsync "$@"
    SH
    FileUtils.chmod(0o755, Dir[File.join(@bin, "*")])
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "an entry still in the -wal file arrives; old -wal and -shm of development are gone" do
    live = File.join(@nas, "production.sqlite3")
    writer = SQLite3::Database.new(live) # stays open: the entry stays in the -wal file
    writer.execute_batch "pragma journal_mode=wal; pragma wal_autocheckpoint=0; create table t(v); insert into t values ('in the wal');"
    assert File.size(live + "-wal").positive?, "entry should be in the -wal file"

    File.write(File.join(@nas, "production_queue.sqlite3"), "queued emails")
    FileUtils.mkdir_p(File.join(@nas, "ab"))
    File.write(File.join(@nas, "ab", "upload"), "file")
    File.write(File.join(@storage, "development.sqlite3-wal"), "stale")
    File.write(File.join(@storage, "development.sqlite3-shm"), "stale")

    status = run_sync

    assert status.success?
    # before opening the copy: opening it would delete these files itself
    assert_not File.exist?(File.join(@storage, "development.sqlite3-wal"))
    assert_not File.exist?(File.join(@storage, "development.sqlite3-shm"))
    copy = SQLite3::Database.new(File.join(@storage, "development.sqlite3"), readonly: true)
    assert_equal "in the wal", copy.get_first_value("select v from t")
    assert_equal "file", File.read(File.join(@storage, "ab", "upload"))
    assert_not File.exist?(File.join(@storage, "production_queue.sqlite3")), "queue database stays on the NAS"
    assert_empty Dir.glob(File.join(@storage, ".sync.*"))
  ensure
    copy&.close
    writer&.close
  end

  test "the snapshot is removed from the NAS afterwards, also when the download fails" do
    system("sqlite3", File.join(@nas, "production.sqlite3"), "create table t(v)", exception: true)

    [ {}, { "FAIL_RSYNC" => "1" } ].each do |env|
      status = run_sync(env)

      assert_not File.exist?("/tmp/kiosk-sync.#{status.pid}") # the script's $$
    end
  end

  test "a missing database is reported" do
    _out, err, status = run_sync_with_output

    assert_not status.success?
    assert_match "database missing or unreadable", err
  end

  test "a failed snapshot leaves the development database untouched" do
    File.write(File.join(@storage, "development.sqlite3"), "mine")
    File.write(File.join(@storage, "development.sqlite3-wal"), "mine")

    assert_not run_sync.success? # no database on the NAS

    assert_equal "mine", File.read(File.join(@storage, "development.sqlite3"))
    assert_equal "mine", File.read(File.join(@storage, "development.sqlite3-wal"))
  end

  test "a failed download leaves the development database untouched" do
    system("sqlite3", File.join(@nas, "production.sqlite3"), "create table t(v)", exception: true)
    File.write(File.join(@storage, "development.sqlite3"), "mine")
    File.write(File.join(@storage, "development.sqlite3-wal"), "mine")

    assert_not run_sync("FAIL_RSYNC" => "1").success?

    assert_equal "mine", File.read(File.join(@storage, "development.sqlite3"))
    assert_equal "mine", File.read(File.join(@storage, "development.sqlite3-wal"))
    assert_empty Dir.glob(File.join(@storage, ".sync.*"))
  end

  private

  def run_sync(env = {})
    run_sync_with_output(env).last
  end

  def run_sync_with_output(env = {})
    env = { "PATH" => "#{@bin}:#{ENV['PATH']}", "SYNC_REMOTE_STORAGE" => @nas }.merge(env)
    Open3.capture3(env, File.join(@dir, "app", "script", "sync"))
  end
end
