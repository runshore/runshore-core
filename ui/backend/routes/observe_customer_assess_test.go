package routes

import (
	"encoding/json"
	"strings"
	"testing"
	"time"
)

const assessTestInventory = "{\"server\": {\"version\": \"8.0.46-0ubuntu0.24.04.5\", \"hostname\": \"vm\", \"settings\": {\"log_bin\": 1, \"sql_mode\": \"ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION\", \"time_zone\": \"SYSTEM\", \"binlog_format\": \"ROW\", \"slow_query_log\": 0, \"long_query_time\": 10.0, \"max_connections\": 151, \"collation_server\": \"utf8mb4_0900_ai_ci\", \"performance_schema\": 1, \"character_set_server\": \"utf8mb4\", \"innodb_buffer_pool_size_mb\": 128, \"innodb_flush_log_at_trx_commit\": 1}, \"uptime_s\": 47.0, \"threads_connected\": 1.0}, \"schemas\": [{\"schema\": \"wordpress\", \"tables\": 4, \"data_mb\": 5.03, \"index_mb\": 0.5, \"rows_est\": 11889}], \"collected_as\": \"runshore_monitor@%\", \"collected_at\": \"2026-11-25T13:39:34Z\", \"largest_tables\": [{\"table\": \"wp_posts\", \"engine\": \"InnoDB\", \"schema\": \"wordpress\", \"data_mb\": 4.52, \"indexes\": 3, \"index_mb\": 0.2, \"rows_est\": 2761, \"primary_key\": 1}, {\"table\": \"wp_postmeta\", \"engine\": \"InnoDB\", \"schema\": \"wordpress\", \"data_mb\": 0.48, \"indexes\": 2, \"index_mb\": 0.27, \"rows_est\": 9124, \"primary_key\": 1}, {\"table\": \"wp_options\", \"engine\": \"InnoDB\", \"schema\": \"wordpress\", \"data_mb\": 0.02, \"indexes\": 3, \"index_mb\": 0.03, \"rows_est\": 3, \"primary_key\": 1}, {\"table\": \"wp_legacy_log\", \"engine\": \"InnoDB\", \"schema\": \"wordpress\", \"data_mb\": 0.02, \"indexes\": 0, \"index_mb\": 0.0, \"rows_est\": 1, \"primary_key\": 0}], \"tables_without_primary_key\": [{\"table\": \"wp_legacy_log\", \"schema\": \"wordpress\", \"rows_est\": 1}]}"
const assessTestAccounts = "[{\"host\": \"%\", \"user\": \"runshore_monitor\", \"locked\": \"N\"}, {\"host\": \"%\", \"user\": \"writer\", \"locked\": \"N\"}, {\"host\": \"localhost\", \"user\": \"debian-sys-maint\", \"locked\": \"N\"}, {\"host\": \"localhost\", \"user\": \"mysql.infoschema\", \"locked\": \"Y\"}, {\"host\": \"localhost\", \"user\": \"mysql.session\", \"locked\": \"Y\"}, {\"host\": \"localhost\", \"user\": \"mysql.sys\", \"locked\": \"Y\"}, {\"host\": \"localhost\", \"user\": \"root\", \"locked\": \"N\"}]"
const assessTestActivity = "{\"collected_at\": \"2026-11-25T14:08:02Z\", \"interval_s\": 5, \"statistics_since\": \"2026-11-25 14:04:52\", \"status_before\": {\"Aborted_connects\": \"2\", \"Bytes_received\": \"48421\", \"Bytes_sent\": \"77416\", \"Com_commit\": \"0\", \"Com_delete\": \"0\", \"Com_insert\": \"0\", \"Com_rollback\": \"0\", \"Com_select\": \"394\", \"Com_update\": \"120\", \"Created_tmp_disk_tables\": \"0\", \"Innodb_row_lock_time\": \"0\", \"Innodb_row_lock_waits\": \"0\", \"Max_used_connections\": \"1\", \"Questions\": \"539\", \"Select_full_join\": \"0\", \"Slow_queries\": \"0\", \"Sort_merge_passes\": \"0\", \"Threads_connected\": \"1\", \"Threads_running\": \"2\", \"Uptime\": \"190\"}, \"status_after\": {\"Aborted_connects\": \"2\", \"Bytes_received\": \"58103\", \"Bytes_sent\": \"88024\", \"Com_commit\": \"0\", \"Com_delete\": \"0\", \"Com_insert\": \"0\", \"Com_rollback\": \"0\", \"Com_select\": \"456\", \"Com_update\": \"180\", \"Created_tmp_disk_tables\": \"0\", \"Innodb_row_lock_time\": \"0\", \"Innodb_row_lock_waits\": \"0\", \"Max_used_connections\": \"1\", \"Questions\": \"664\", \"Select_full_join\": \"0\", \"Slow_queries\": \"0\", \"Sort_merge_passes\": \"0\", \"Threads_connected\": \"1\", \"Threads_running\": \"2\", \"Uptime\": \"195\"}, \"top_by_time\": [{\"count\": 120, \"avg_ms\": 1.86, \"digest\": \"SELECT COUNT ( * ) FROM `wp_postmeta` WHERE `meta_key` = ?\", \"schema\": \"wordpress\", \"total_s\": 0.223, \"last_seen\": \"2026-11-25 14:04:53\", \"rows_sent\": 120, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 120, \"rows_examined\": 1080000}, {\"count\": 180, \"avg_ms\": 0.797, \"digest\": \"UPDATE `wp_options` SET `option_value` = ? WHERE `option_name` = ?\", \"schema\": \"wordpress\", \"total_s\": 0.144, \"last_seen\": \"2026-11-25 14:07:57\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 180}, {\"count\": 180, \"avg_ms\": 0.194, \"digest\": \"SELECT `option_value` FROM `wp_options` WHERE `option_name` = ?\", \"schema\": \"wordpress\", \"total_s\": 0.035, \"last_seen\": \"2026-11-25 14:07:57\", \"rows_sent\": 180, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 180}, {\"count\": 120, \"avg_ms\": 0.212, \"digest\": \"SELECT `ID` , `post_title` FROM `wp_posts` WHERE `post_status` = ? ORDER BY `post_date` DESC LIMIT ?\", \"schema\": \"wordpress\", \"total_s\": 0.025, \"last_seen\": \"2026-11-25 14:04:53\", \"rows_sent\": 1200, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 1200}, {\"count\": 1, \"avg_ms\": 14.658, \"digest\": \"CREATE SYSTEM_USER IF NOT EXISTS ? @? IDENTIFIED BY ?\", \"schema\": null, \"total_s\": 0.015, \"last_seen\": \"2026-11-25 14:04:52\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 0}, {\"count\": 1, \"avg_ms\": 1.49, \"digest\": \"GRANT ALL ON `wordpress` . * TO ? @?\", \"schema\": null, \"total_s\": 0.001, \"last_seen\": \"2026-11-25 14:04:52\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 0}], \"top_by_count\": [{\"count\": 180, \"avg_ms\": 0.194, \"digest\": \"SELECT `option_value` FROM `wp_options` WHERE `option_name` = ?\", \"schema\": \"wordpress\", \"total_s\": 0.035, \"last_seen\": \"2026-11-25 14:07:57\", \"rows_sent\": 180, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 180}, {\"count\": 180, \"avg_ms\": 0.797, \"digest\": \"UPDATE `wp_options` SET `option_value` = ? WHERE `option_name` = ?\", \"schema\": \"wordpress\", \"total_s\": 0.144, \"last_seen\": \"2026-11-25 14:07:57\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 180}, {\"count\": 120, \"avg_ms\": 0.212, \"digest\": \"SELECT `ID` , `post_title` FROM `wp_posts` WHERE `post_status` = ? ORDER BY `post_date` DESC LIMIT ?\", \"schema\": \"wordpress\", \"total_s\": 0.025, \"last_seen\": \"2026-11-25 14:04:53\", \"rows_sent\": 1200, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 1200}, {\"count\": 120, \"avg_ms\": 1.86, \"digest\": \"SELECT COUNT ( * ) FROM `wp_postmeta` WHERE `meta_key` = ?\", \"schema\": \"wordpress\", \"total_s\": 0.223, \"last_seen\": \"2026-11-25 14:04:53\", \"rows_sent\": 120, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 120, \"rows_examined\": 1080000}, {\"count\": 1, \"avg_ms\": 14.658, \"digest\": \"CREATE SYSTEM_USER IF NOT EXISTS ? @? IDENTIFIED BY ?\", \"schema\": null, \"total_s\": 0.015, \"last_seen\": \"2026-11-25 14:04:52\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 0}, {\"count\": 1, \"avg_ms\": 1.49, \"digest\": \"GRANT ALL ON `wordpress` . * TO ? @?\", \"schema\": null, \"total_s\": 0.001, \"last_seen\": \"2026-11-25 14:04:52\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 14:04:52\", \"no_index_used\": 0, \"rows_examined\": 0}], \"waits\": [{\"count\": 2608, \"event\": \"wait/io/file/innodb/innodb_data_file\", \"total_s\": 0.504}, {\"count\": 1100, \"event\": \"wait/io/file/innodb/innodb_log_file\", \"total_s\": 0.415}, {\"count\": 5, \"event\": \"wait/io/file/sql/ERRMSG\", \"total_s\": 0.407}, {\"count\": 1081740, \"event\": \"wait/io/table/sql/handler\", \"total_s\": 0.222}, {\"count\": 350, \"event\": \"wait/io/file/innodb/innodb_dblwr_file\", \"total_s\": 0.147}, {\"count\": 1385, \"event\": \"wait/io/file/sql/binlog\", \"total_s\": 0.042}, {\"count\": 70, \"event\": \"wait/io/file/innodb/innodb_temp_file\", \"total_s\": 0.008}, {\"count\": 15, \"event\": \"wait/io/file/sql/casetest\", \"total_s\": 0.002}, {\"count\": 23, \"event\": \"wait/io/file/sql/binlog_index\", \"total_s\": 0.001}, {\"count\": 600, \"event\": \"wait/lock/table/sql/handler\", \"total_s\": 0.001}], \"lock_waits_now\": 0, \"replica\": false, \"replica_lag_s\": null}"
const assessWordPressInventory = "{\"collected_at\": \"2026-11-25T15:11:35Z\", \"server\": {\"version\": \"8.0.46-0ubuntu0.24.04.5\", \"uptime_s\": 7620, \"settings\": {\"innodb_buffer_pool_size_mb\": 128, \"max_connections\": 151, \"character_set_server\": \"utf8mb4\", \"performance_schema\": 1, \"slow_query_log\": 0, \"long_query_time\": 10.0, \"log_bin\": 1, \"binlog_format\": \"ROW\"}}, \"schemas\": [{\"schema\": \"wordpress\", \"tables\": 12, \"data_mb\": 0.28, \"index_mb\": 0.45, \"rows_est\": 149}], \"largest_tables\": [{\"schema\": \"wordpress\", \"table\": \"wp_options\", \"engine\": \"InnoDB\", \"rows_est\": 128, \"data_mb\": 0.11, \"index_mb\": 0.03, \"indexes\": 3, \"primary_key\": 1}], \"tables_without_primary_key\": []}"
const assessWordPressActivity = "{\"collected_at\": \"2026-11-25T15:00:06Z\", \"interval_s\": 5, \"statistics_since\": \"2026-11-25 13:24:55\", \"status_before\": {\"Uptime\": \"7000\", \"Questions\": \"1000\", \"Max_used_connections\": \"5\", \"Threads_connected\": \"2\", \"Innodb_row_lock_waits\": \"0\"}, \"status_after\": {\"Uptime\": \"7005\", \"Questions\": \"1021\", \"Max_used_connections\": \"5\", \"Threads_connected\": \"2\", \"Innodb_row_lock_waits\": \"0\"}, \"top_by_time\": [{\"digest\": \"INSERT INTO `wp_options` ( `option_name` , `option_value` , `autoload` ) VALUES (...) ON DUPLICATE KEY UPDATE `option_name` = VALUES ( `option_name` )\", \"schema\": \"wordpress\", \"count\": 20, \"total_s\": 3.634, \"avg_ms\": 181.68, \"rows_examined\": 0, \"rows_sent\": 0, \"no_index_used\": 0}, {\"digest\": \"UPDATE `wp_options` SET `option_value` = ? , `autoload` = ? WHERE `option_name` = ?\", \"schema\": \"wordpress\", \"count\": 22, \"total_s\": 3.138, \"avg_ms\": 142.62, \"rows_examined\": 22, \"rows_sent\": 0, \"no_index_used\": 0}, {\"digest\": \"DELETE FROM `wp_options` WHERE `option_name` = ?\", \"schema\": \"wordpress\", \"count\": 15, \"total_s\": 1.57, \"avg_ms\": 104.69, \"rows_examined\": 15, \"rows_sent\": 0, \"no_index_used\": 0}, {\"digest\": \"SELECT `option_name` , `option_value` FROM `wp_options` WHERE `autoload` IN (...)\", \"schema\": \"wordpress\", \"count\": 24, \"total_s\": 0.117, \"avg_ms\": 4.88, \"rows_examined\": 3185, \"rows_sent\": 2841, \"no_index_used\": 24}], \"top_by_count\": [], \"waits\": [{\"event\": \"wait/io/file/innodb/innodb_log_file\", \"count\": 752, \"total_s\": 18.839}, {\"event\": \"wait/io/file/innodb/innodb_data_file\", \"count\": 1860, \"total_s\": 9.553}, {\"event\": \"wait/io/file/innodb/innodb_dblwr_file\", \"count\": 222, \"total_s\": 8.592}, {\"event\": \"wait/io/file/sql/binlog\", \"count\": 263, \"total_s\": 3.092}], \"lock_waits_now\": 0, \"replica\": false, \"replica_lag_s\": null}"

func findingIDs(a customerDBAssessment) map[string]customerDBFinding {
	m := map[string]customerDBFinding{}
	for _, f := range append(a.Findings, a.Gaps...) {
		m[f.ID] = f
	}
	return m
}

// Real readings from a MySQL 8.0.46 test server with a WordPress-style schema
// (one table deliberately without a primary key, a COUNT query without an index).
func TestAssessMySQLRealReadings(t *testing.T) {
	a := assessMySQL(json.RawMessage(assessTestInventory), json.RawMessage(assessTestAccounts), json.RawMessage(assessTestActivity), time.Now())
	ids := findingIDs(a)
	for _, want := range []string{"version-eol", "slowlog-off", "no-pk", "no-index", "rows-ratio", "gap-host", "gap-backup", "gap-ha", "gap-questionnaire", "gap-window"} {
		if _, ok := ids[want]; !ok {
			t.Errorf("missing finding %s", want)
		}
	}
	for _, notWanted := range []string{"perfschema-off", "binlog-off", "anon-account", "gap-accounts", "replica-lag"} {
		if _, ok := ids[notWanted]; ok {
			t.Errorf("unexpected finding %s", notWanted)
		}
	}
	if a.Status != "red" || ids["no-pk"].Label != "verified" || ids["no-index"].Label != "observed" || ids["gap-backup"].Label != "not verifiable" {
		t.Fatalf("status/labels wrong: %s %+v", a.Status, ids["no-pk"])
	}
	if !strings.Contains(ids["no-pk"].Evidence, "wp_legacy_log") {
		t.Errorf("no-pk evidence should name the table: %s", ids["no-pk"].Evidence)
	}
	if a.Findings[0].Severity != "high" {
		t.Error("findings must be sorted high first")
	}
}

// Numbers from the live WordPress customer site (25 Nov 2026 screenshots).
func TestAssessMySQLWordPressSlowCommits(t *testing.T) {
	a := assessMySQL(json.RawMessage(assessWordPressInventory), json.RawMessage("null"), json.RawMessage(assessWordPressActivity), time.Now())
	ids := findingIDs(a)
	sc, ok := ids["slow-commits"]
	if !ok || sc.Label != "observed" || !strings.Contains(sc.Evidence, "182 ms") || !strings.Contains(sc.Evidence, "innodb_log_file 18.8 s") {
		t.Fatalf("slow-commits finding wrong: %+v", sc)
	}
	if f, ok := ids["no-index-small"]; !ok || f.Severity != "info" {
		t.Error("autoload scan of the 128-row wp_options table must be reported as information only")
	}
	if _, ok := ids["no-index"]; ok {
		t.Error("a scan of a small table must not be a Low finding")
	}
	if _, ok := ids["gap-accounts"]; !ok {
		t.Error("accounts unknown must be listed as a gap")
	}
	if _, ok := ids["no-pk"]; ok {
		t.Error("all WordPress tables have primary keys")
	}
	if _, ok := ids["bufferpool"]; ok {
		t.Error("0.73 MB fits in a 128 MB buffer pool")
	}
}

func TestAssessSaveLoad(t *testing.T) {
	root := t.TempDir()
	a := assessMySQL(json.RawMessage(assessWordPressInventory), json.RawMessage("null"), json.RawMessage(assessWordPressActivity), time.Now())
	a.Name = "acme-mysql"
	if err := saveCustomerDBAssessment(root, a); err != nil {
		t.Fatal(err)
	}
	b, err := loadCustomerDBAssessment(root, "acme-mysql")
	if err != nil || b.Status != a.Status || len(b.Findings) != len(a.Findings) {
		t.Fatalf("load: %v", err)
	}
}

// Readings taken 25 Nov 2026 from the MySQL 8.0.46 test server with the phase 5.2
// discovery (TLS, binlog retention, redo size, account flags) and a short write load.
const assessV52Inventory = "{\"server\": {\"version\": \"8.0.46-0ubuntu0.24.04.5\", \"hostname\": \"vm\", \"settings\": {\"log_bin\": 1, \"have_ssl\": \"YES\", \"sql_mode\": \"ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION\", \"time_zone\": \"SYSTEM\", \"sync_binlog\": \"1\", \"binlog_format\": \"ROW\", \"slow_query_log\": 0, \"long_query_time\": 10.0, \"max_connections\": 151, \"collation_server\": \"utf8mb4_0900_ai_ci\", \"expire_logs_days\": \"0\", \"performance_schema\": 1, \"character_set_server\": \"utf8mb4\", \"innodb_log_file_size\": \"50331648\", \"innodb_redo_log_capacity\": \"104857600\", \"require_secure_transport\": \"OFF\", \"innodb_log_files_in_group\": \"2\", \"binlog_expire_logs_seconds\": \"2592000\", \"innodb_buffer_pool_size_mb\": 128, \"innodb_flush_log_at_trx_commit\": 1}, \"uptime_s\": 29.0, \"threads_connected\": 1.0, \"this_connection_tls\": 1}, \"schemas\": [{\"schema\": \"wordpress\", \"tables\": 4, \"data_mb\": 5.03, \"index_mb\": 0.50, \"rows_est\": 11889}], \"collected_as\": \"runshore_monitor@%\", \"collected_at\": \"2026-11-25T18:21:53Z\", \"largest_tables\": [{\"table\": \"wp_posts\", \"engine\": \"InnoDB\", \"schema\": \"wordpress\", \"data_mb\": 4.52, \"indexes\": 3, \"index_mb\": 0.20, \"rows_est\": 2761, \"primary_key\": 1}, {\"table\": \"wp_postmeta\", \"engine\": \"InnoDB\", \"schema\": \"wordpress\", \"data_mb\": 0.48, \"indexes\": 2, \"index_mb\": 0.27, \"rows_est\": 9124, \"primary_key\": 1}, {\"table\": \"wp_options\", \"engine\": \"InnoDB\", \"schema\": \"wordpress\", \"data_mb\": 0.02, \"indexes\": 3, \"index_mb\": 0.03, \"rows_est\": 3, \"primary_key\": 1}, {\"table\": \"wp_legacy_log\", \"engine\": \"InnoDB\", \"schema\": \"wordpress\", \"data_mb\": 0.02, \"indexes\": 0, \"index_mb\": 0.00, \"rows_est\": 1, \"primary_key\": 0}], \"tables_without_primary_key\": [{\"table\": \"wp_legacy_log\", \"schema\": \"wordpress\", \"rows_est\": 1}]}"
const assessV52Accounts = "[{\"host\": \"%\", \"user\": \"limited\", \"grant\": false, \"super\": false, \"locked\": \"N\", \"no_password\": false}, {\"host\": \"%\", \"user\": \"runshore_monitor\", \"grant\": false, \"super\": false, \"locked\": \"N\", \"no_password\": false}, {\"host\": \"%\", \"user\": \"wpapp\", \"grant\": false, \"super\": false, \"locked\": \"N\", \"no_password\": false}, {\"host\": \"%\", \"user\": \"writer\", \"grant\": false, \"super\": false, \"locked\": \"N\", \"no_password\": false}, {\"host\": \"localhost\", \"user\": \"debian-sys-maint\", \"grant\": true, \"super\": true, \"locked\": \"N\", \"no_password\": false}, {\"host\": \"localhost\", \"user\": \"mysql.infoschema\", \"grant\": false, \"super\": false, \"locked\": \"Y\", \"no_password\": false}, {\"host\": \"localhost\", \"user\": \"mysql.session\", \"grant\": false, \"super\": true, \"locked\": \"Y\", \"no_password\": false}, {\"host\": \"localhost\", \"user\": \"mysql.sys\", \"grant\": false, \"super\": false, \"locked\": \"Y\", \"no_password\": false}, {\"host\": \"localhost\", \"user\": \"root\", \"grant\": true, \"super\": true, \"locked\": \"N\", \"no_password\": false}]"
const assessV52Activity = "{\"collected_at\":\"2026-11-25T18:21:53Z\",\"interval_s\":5,\"statistics_since\":\"2026-11-25 18:21:25\",\"status_before\":{\"Aborted_connects\":\"4\",\"Bytes_received\":\"21420\",\"Bytes_sent\":\"18363\",\"Com_commit\":\"0\",\"Com_delete\":\"0\",\"Com_insert\":\"12\",\"Com_rollback\":\"0\",\"Com_select\":\"60\",\"Com_update\":\"0\",\"Created_tmp_disk_tables\":\"0\",\"Created_tmp_tables\":\"13\",\"Innodb_data_fsyncs\":\"138\",\"Innodb_os_log_written\":\"92160\",\"Innodb_row_lock_time\":\"0\",\"Innodb_row_lock_waits\":\"0\",\"Max_used_connections\":\"2\",\"Questions\":\"122\",\"Select_full_join\":\"2\",\"Slow_queries\":\"0\",\"Sort_merge_passes\":\"0\",\"Threads_connected\":\"1\",\"Threads_running\":\"2\",\"Uptime\":\"24\"},\"status_after\":{\"Aborted_connects\":\"4\",\"Bytes_received\":\"159635\",\"Bytes_sent\":\"174299\",\"Com_commit\":\"0\",\"Com_delete\":\"0\",\"Com_insert\":\"300\",\"Com_rollback\":\"0\",\"Com_select\":\"637\",\"Com_update\":\"0\",\"Created_tmp_disk_tables\":\"0\",\"Created_tmp_tables\":\"14\",\"Innodb_data_fsyncs\":\"845\",\"Innodb_os_log_written\":\"581120\",\"Innodb_row_lock_time\":\"0\",\"Innodb_row_lock_waits\":\"0\",\"Max_used_connections\":\"2\",\"Questions\":\"1565\",\"Select_full_join\":\"2\",\"Slow_queries\":\"0\",\"Sort_merge_passes\":\"0\",\"Threads_connected\":\"1\",\"Threads_running\":\"2\",\"Uptime\":\"29\"},\"top_by_time\":[{\"count\": 300, \"avg_ms\": 0.731, \"digest\": \"INSERT INTO `wordpress` . `zz_load` ( `v` ) VALUES ( REPEAT (...) )\", \"schema\": null, \"total_s\": 0.219, \"last_seen\": \"2026-11-25 18:21:51\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 18:21:47\", \"no_index_used\": 0, \"rows_examined\": 0}, {\"count\": 300, \"avg_ms\": 0.619, \"digest\": \"CREATE TABLE IF NOT EXISTS `wordpress` . `zz_load` ( `id` INTEGER PRIMARY KEY AUTO_INCREMENT , `v` VARCHARACTER (?) )\", \"schema\": null, \"total_s\": 0.186, \"last_seen\": \"2026-11-25 18:21:51\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 18:21:47\", \"no_index_used\": 0, \"rows_examined\": 0}, {\"count\": 300, \"avg_ms\": 0.183, \"digest\": \"SELECT * FROM `wordpress` . `wp_options` ORDER BY `option_value` LIMIT ?\", \"schema\": null, \"total_s\": 0.055, \"last_seen\": \"2026-11-25 18:21:51\", \"rows_sent\": 300, \"first_seen\": \"2026-11-25 18:21:47\", \"no_index_used\": 300, \"rows_examined\": 1200}, {\"count\": 1, \"avg_ms\": 0.045, \"digest\": \"SELECT ?\", \"schema\": null, \"total_s\": 0.0, \"last_seen\": \"2026-11-25 18:21:25\", \"rows_sent\": 1, \"first_seen\": \"2026-11-25 18:21:25\", \"no_index_used\": 0, \"rows_examined\": 1}],\"top_by_count\":[{\"count\": 300, \"avg_ms\": 0.619, \"digest\": \"CREATE TABLE IF NOT EXISTS `wordpress` . `zz_load` ( `id` INTEGER PRIMARY KEY AUTO_INCREMENT , `v` VARCHARACTER (?) )\", \"schema\": null, \"total_s\": 0.186, \"last_seen\": \"2026-11-25 18:21:51\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 18:21:47\", \"no_index_used\": 0, \"rows_examined\": 0}, {\"count\": 300, \"avg_ms\": 0.731, \"digest\": \"INSERT INTO `wordpress` . `zz_load` ( `v` ) VALUES ( REPEAT (...) )\", \"schema\": null, \"total_s\": 0.219, \"last_seen\": \"2026-11-25 18:21:51\", \"rows_sent\": 0, \"first_seen\": \"2026-11-25 18:21:47\", \"no_index_used\": 0, \"rows_examined\": 0}, {\"count\": 300, \"avg_ms\": 0.183, \"digest\": \"SELECT * FROM `wordpress` . `wp_options` ORDER BY `option_value` LIMIT ?\", \"schema\": null, \"total_s\": 0.055, \"last_seen\": \"2026-11-25 18:21:51\", \"rows_sent\": 300, \"first_seen\": \"2026-11-25 18:21:47\", \"no_index_used\": 300, \"rows_examined\": 1200}, {\"count\": 1, \"avg_ms\": 0.045, \"digest\": \"SELECT ?\", \"schema\": null, \"total_s\": 0.0, \"last_seen\": \"2026-11-25 18:21:25\", \"rows_sent\": 1, \"first_seen\": \"2026-11-25 18:21:25\", \"no_index_used\": 0, \"rows_examined\": 1}],\"waits\":[{\"count\": 1803, \"event\": \"wait/io/file/innodb/innodb_log_file\", \"total_s\": 0.207}, {\"count\": 1220, \"event\": \"wait/io/file/sql/binlog\", \"total_s\": 0.168}, {\"count\": 1462, \"event\": \"wait/io/file/innodb/innodb_data_file\", \"total_s\": 0.061}, {\"count\": 1500, \"event\": \"wait/io/table/sql/handler\", \"total_s\": 0.018}, {\"count\": 90, \"event\": \"wait/io/file/innodb/innodb_dblwr_file\", \"total_s\": 0.017}, {\"count\": 60, \"event\": \"wait/io/file/innodb/innodb_temp_file\", \"total_s\": 0.003}, {\"count\": 15, \"event\": \"wait/io/file/sql/casetest\", \"total_s\": 0.001}, {\"count\": 23, \"event\": \"wait/io/file/sql/binlog_index\", \"total_s\": 0.001}, {\"count\": 600, \"event\": \"wait/lock/table/sql/handler\", \"total_s\": 0.001}, {\"count\": 5, \"event\": \"wait/io/file/sql/ERRMSG\", \"total_s\": 0.0}],\"lock_waits_now\":0,\"replica\":false,\"replica_lag_s\":null}"

func TestAssessMySQLPhase52Checks(t *testing.T) {
	a := assessMySQL(json.RawMessage(assessV52Inventory), json.RawMessage(assessV52Accounts), json.RawMessage(assessV52Activity), time.Now())
	ids := findingIDs(a)
	passed := map[string]customerDBPassed{}
	for _, p := range a.Passed {
		passed[p.ID] = p
	}
	if f, ok := ids["tls"]; !ok || f.Severity != "low" || !strings.Contains(f.Evidence, "require_secure_transport = OFF") {
		t.Errorf("tls finding wrong: %+v", f)
	}
	if f := ids["version-eol"]; f.Reference == "" || strings.Contains(f.Evidence, "release notes") {
		t.Errorf("EOL must name its outside source in Reference: %+v", f)
	}
	if f := ids["slowlog-off"]; f.Severity != "info" {
		t.Errorf("slow query log off is information only: %+v", f)
	}
	for _, want := range []string{"perfschema", "binlog", "binlog-retention", "charset", "bufferpool", "innodb", "accounts", "connections", "lock-waits", "durability"} {
		if _, ok := passed[want]; !ok {
			t.Errorf("missing passed check %s", want)
		}
	}
	// The test schema keeps one table without a primary key, and the write load
	// (about 350 MB of redo per hour against a 100 MB redo log) must be flagged.
	if _, ok := ids["no-pk"]; !ok {
		t.Error("wp_legacy_log has no primary key")
	}
	if f := ids["redo-size"]; f.Severity != "low" || !strings.Contains(f.Evidence, "Redo log 100 MB") {
		t.Errorf("redo-size wrong: %+v", f)
	}
	if !strings.Contains(passed["binlog-retention"].Evidence, "30 days") || !strings.Contains(passed["durability"].Evidence, "sync_binlog = 1") {
		t.Errorf("passed evidence wrong: %+v %+v", passed["binlog-retention"], passed["durability"])
	}
	for _, notWanted := range []string{"no-password", "remote-root", "admin-accounts", "anon-account", "gap-accounts"} {
		if _, ok := ids[notWanted]; ok {
			t.Errorf("unexpected %s: root@localhost and system accounts are expected to hold rights", notWanted)
		}
	}
	if len(a.Actions) == 0 || !strings.HasPrefix(a.Actions[0], "MySQL 8.0 is past") || !strings.Contains(a.Actions[len(a.Actions)-1], "Backups and recovery") {
		t.Errorf("actions wrong: %q", a.Actions)
	}
	if strings.Contains(a.Summary, "(s)") || a.Facts["uptime"] == "" {
		t.Errorf("summary/facts wrong: %s %v", a.Summary, a.Facts)
	}
}

func TestAssessAccountRisks(t *testing.T) {
	accts := `[{"user":"root","host":"%","locked":"N","super":true,"grant":true,"no_password":false},
	 {"user":"wpapp","host":"%","locked":"N","super":true,"grant":false,"no_password":false},
	 {"user":"guest","host":"%","locked":"N","super":false,"grant":false,"no_password":true},
	 {"user":"old","host":"%","locked":"Y","super":true,"grant":true,"no_password":true},
	 {"user":"debian-sys-maint","host":"localhost","locked":"N","super":true,"grant":true,"no_password":false}]`
	a := assessMySQL(json.RawMessage(assessV52Inventory), json.RawMessage(accts), json.RawMessage(assessV52Activity), time.Now())
	ids := findingIDs(a)
	if f := ids["no-password"]; f.Severity != "high" || !strings.Contains(f.Evidence, "guest") || strings.Contains(f.Evidence, "old") {
		t.Errorf("no-password wrong (locked accounts are skipped): %+v", f)
	}
	if f := ids["remote-root"]; !strings.Contains(f.Evidence, "'root'@'%'") {
		t.Errorf("remote-root wrong: %+v", f)
	}
	if f := ids["admin-accounts"]; !strings.Contains(f.Evidence, "wpapp") || strings.Contains(f.Evidence, "debian-sys-maint") {
		t.Errorf("admin-accounts wrong: %+v", f)
	}
}

func TestAssessShortenAndCount(t *testing.T) {
	if got := assessShorten("SELECT `a` FROM `table_one` JOIN `table_two` ON x", 30); strings.HasSuffix(strings.TrimSuffix(got, "..."), "tab") || !strings.HasSuffix(got, "...") {
		t.Errorf("cut must fall on a word boundary: %q", got)
	}
	if assessCount(1, "finding", "findings") != "1 finding" || assessCount(2, "finding", "findings") != "2 findings" {
		t.Error("count wording")
	}
	if got := assessTablesIn("SELECT * FROM `wp_terms` AS `t` INNER JOIN `wordpress` . `wp_term_taxonomy` AS `tt`"); len(got) != 2 || got[1] != "wp_term_taxonomy" {
		t.Errorf("tables: %v", got)
	}
}

func TestAssessRedoNotMeasuredWhenIdle(t *testing.T) {
	idle := strings.Replace(assessV52Activity, `"Innodb_os_log_written":"581120"`, `"Innodb_os_log_written":"92160"`, 1)
	if idle == assessV52Activity {
		t.Fatal("test data changed: redo counter not found")
	}
	a := assessMySQL(json.RawMessage(assessV52Inventory), json.RawMessage(assessV52Accounts), json.RawMessage(idle), time.Now())
	ids := findingIDs(a)
	if g, ok := ids["gap-redo"]; !ok || !strings.Contains(g.Evidence, "Not measured") {
		t.Fatalf("an idle reading must say the redo check was not measured: %+v", g)
	}
	if _, ok := ids["redo-size"]; ok {
		t.Error("no redo-size finding without writes")
	}
}
