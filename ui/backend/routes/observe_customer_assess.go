package routes

// dbplat-observe-assess: Customer Integration > Assess.
//
// Builds a customer database assessment from the latest Discover and Activity
// readings. Pure rules, no database access here: the engine script has already
// read everything (read-only). Every finding carries evidence, severity, impact,
// an action and a label saying how sure it is:
//   verified          read directly from the database's own catalogue or settings
//   observed          measured from activity during the collection window
//   customer-supplied must come from the customer (not readable from the database)
//   not verifiable    RunShore cannot see it over a database connection
// A finding that also rests on an outside fact (for example a vendor's support
// dates) names that source in Reference. A configuration existing is never
// reported as proof that something works. Checks that passed are listed too
// ("Checked and fine"), so the report shows what was covered.

import (
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

const customerDBAssessDir = "shared/runtime/observe/assess"

type customerDBFinding struct {
	ID       string `json:"id"`
	Title    string `json:"title"`
	Severity string `json:"severity"` // high, medium, low, info
	Label    string `json:"label"`    // verified, observed, customer-supplied, not verifiable
	Evidence string `json:"evidence"`
	Impact   string `json:"impact"`
	Action   string `json:"action"`
	// Reference names an outside source the finding also relies on.
	Reference string `json:"reference,omitempty"`
}

// customerDBPassed is a check that found nothing to report.
type customerDBPassed struct {
	ID       string `json:"id"`
	Title    string `json:"title"`
	Evidence string `json:"evidence"`
}

type customerDBAssessment struct {
	Name        string              `json:"name"`
	Customer    string              `json:"customer"`
	Engine      string              `json:"engine"`
	CreatedAt   string              `json:"created_at"`
	Status      string              `json:"status"` // red, amber, green
	Summary     string              `json:"summary"`
	Actions     []string            `json:"actions"`
	Findings    []customerDBFinding `json:"findings"`
	Passed      []customerDBPassed  `json:"passed"`
	Gaps        []customerDBFinding `json:"gaps"`
	Facts       map[string]string   `json:"facts"`
	QueriesRun  []string            `json:"queries_run"`
	DiscoveryAt string              `json:"discovery_at"`
	ActivityAt  string              `json:"activity_at"`
}

// num turns a JSON value (number, numeric string, bool or null) into a float.
func assessNum(v any) float64 {
	switch x := v.(type) {
	case float64:
		return x
	case string:
		f, err := strconv.ParseFloat(strings.TrimSpace(x), 64)
		if err == nil {
			return f
		}
	case bool:
		if x {
			return 1
		}
	}
	return 0
}

func assessStr(v any) string {
	switch x := v.(type) {
	case string:
		return x
	case float64:
		return strconv.FormatFloat(x, 'f', -1, 64)
	case bool:
		return strconv.FormatBool(x)
	case nil:
		return ""
	}
	return fmt.Sprint(v)
}

func assessObj(v any) map[string]any {
	if m, ok := v.(map[string]any); ok {
		return m
	}
	return map[string]any{}
}

func assessList(v any) []map[string]any {
	out := []map[string]any{}
	if arr, ok := v.([]any); ok {
		for _, item := range arr {
			if m, ok := item.(map[string]any); ok {
				out = append(out, m)
			}
		}
	}
	return out
}

// assessShorten cuts long text at a word boundary and marks the cut.
func assessShorten(s string, n int) string {
	s = strings.Join(strings.Fields(s), " ")
	if len(s) <= n {
		return s
	}
	cut := s[:n-3]
	if i := strings.LastIndex(cut, " "); i > n/2 {
		cut = cut[:i]
	}
	return strings.TrimRight(cut, " ,;") + "..."
}

// assessCount writes "1 finding" / "2 findings".
func assessCount(n int, one, many string) string {
	if n == 1 {
		return "1 " + one
	}
	return strconv.Itoa(n) + " " + many
}

// assessDuration writes seconds as minutes, hours or days.
func assessDuration(sec float64) string {
	switch {
	case sec < 90:
		return fmt.Sprintf("%.0f s", sec)
	case sec < 5400:
		return fmt.Sprintf("%.0f min", sec/60)
	case sec < 172800:
		return fmt.Sprintf("%.1f h", sec/3600)
	default:
		return fmt.Sprintf("%.0f days", sec/86400)
	}
}

// assessTablesIn returns the table names a statement digest reads or writes.
var assessTableRe = regexp.MustCompile("(?i)\\b(?:FROM|JOIN|UPDATE|INTO)\\s+`?([A-Za-z0-9_$]+)`?(?:\\s*\\.\\s*`?([A-Za-z0-9_$]+)`?)?")

func assessTablesIn(digest string) []string {
	var out []string
	for _, m := range assessTableRe.FindAllStringSubmatch(digest, -1) {
		name := m[1]
		if m[2] != "" {
			name = m[2]
		}
		out = append(out, strings.ToLower(name))
	}
	return out
}

// assessSystemAccounts are created by MySQL or the OS package and expected to hold rights.
var assessSystemAccounts = map[string]bool{"mysql.sys": true, "mysql.session": true, "mysql.infoschema": true, "debian-sys-maint": true}

var severityRank = map[string]int{"high": 0, "medium": 1, "low": 2, "info": 3}

// assessMySQL applies the MySQL rules. inventory and activity are the saved
// Discover and Activity JSON; accounts may be null.
func assessMySQL(inventoryRaw, accountsRaw, activityRaw json.RawMessage, now time.Time) customerDBAssessment {
	var inv, act map[string]any
	var accounts []any
	_ = json.Unmarshal(inventoryRaw, &inv)
	_ = json.Unmarshal(activityRaw, &act)
	accountsKnown := json.Unmarshal(accountsRaw, &accounts) == nil && accounts != nil

	server := assessObj(inv["server"])
	settings := assessObj(server["settings"])
	version := assessStr(server["version"])

	a := customerDBAssessment{Engine: "mysql", CreatedAt: now.UTC().Format(time.RFC3339), Facts: map[string]string{},
		DiscoveryAt: assessStr(inv["collected_at"]), ActivityAt: assessStr(act["collected_at"]),
		Actions: []string{}, Findings: []customerDBFinding{}, Passed: []customerDBPassed{}, Gaps: []customerDBFinding{}}
	add := func(f customerDBFinding) { a.Findings = append(a.Findings, f) }
	gap := func(f customerDBFinding) { a.Gaps = append(a.Gaps, f) }
	ok := func(id, title, evidence string) {
		a.Passed = append(a.Passed, customerDBPassed{ID: id, Title: title, Evidence: evidence})
	}
	has := func(m map[string]any, k string) bool { v, found := m[k]; return found && v != nil }

	// ---- facts for the summary page
	var dataMB, indexMB float64
	tables := 0
	for _, s := range assessList(inv["schemas"]) {
		dataMB += assessNum(s["data_mb"])
		indexMB += assessNum(s["index_mb"])
		tables += int(assessNum(s["tables"]))
	}
	uptime := assessNum(server["uptime_s"])
	a.Facts["version"] = version
	a.Facts["data_and_indexes_mb"] = strconv.FormatFloat(math.Round((dataMB+indexMB)*100)/100, 'f', -1, 64)
	a.Facts["schemas"] = strconv.Itoa(len(assessList(inv["schemas"])))
	a.Facts["tables"] = strconv.Itoa(tables)
	a.Facts["buffer_pool_mb"] = assessStr(settings["innodb_buffer_pool_size_mb"])
	a.Facts["statistics_since"] = assessStr(act["statistics_since"])
	if uptime > 0 {
		a.Facts["uptime"] = assessDuration(uptime)
	}

	// ---- version support
	if strings.HasPrefix(version, "8.0.") {
		add(customerDBFinding{ID: "version-eol", Title: "MySQL 8.0 is past Oracle's end of support", Severity: "high", Label: "verified",
			Evidence:  "Server version " + version + " (read from the server). Oracle's support for MySQL 8.0 ended in April 2026; 8.0.46 is the last 8.0 release.",
			Impact:    "No further fixes from Oracle, including security fixes. An operating-system vendor may still patch its own package (customer-supplied).",
			Action:    "Plan an upgrade to MySQL 8.4 LTS. Confirm with the customer whether their OS vendor still provides security updates for this package.",
			Reference: "Oracle MySQL 8.0 release notes and support lifecycle"})
	} else if strings.HasPrefix(version, "5.") {
		add(customerDBFinding{ID: "version-eol", Title: "MySQL " + version + " is long out of support", Severity: "high", Label: "verified",
			Evidence: "Server version " + version + " (read from the server).", Impact: "No fixes of any kind.",
			Action: "Upgrade to MySQL 8.4 LTS (through 8.0 as needed).", Reference: "Oracle MySQL support lifecycle"})
	} else if version != "" {
		ok("version", "Supported MySQL release line", "Server version "+version+".")
	}

	// ---- configuration
	if assessNum(settings["performance_schema"]) == 0 {
		add(customerDBFinding{ID: "perfschema-off", Title: "performance_schema is off", Severity: "high", Label: "verified",
			Evidence: "performance_schema = OFF", Impact: "No statement statistics: the workload cannot be measured or monitored.",
			Action: "Switch it on (performance_schema = ON in the configuration; needs a restart)."})
	} else {
		ok("perfschema", "performance_schema is on", "Statement and wait statistics are available.")
	}
	logBin := assessNum(settings["log_bin"]) != 0
	if !logBin {
		add(customerDBFinding{ID: "binlog-off", Title: "Binary log is off", Severity: "medium", Label: "verified",
			Evidence: "log_bin = OFF", Impact: "Point-in-time recovery and replication are not possible; recovery is limited to the last full backup.",
			Action: "Switch on the binary log if recovery to a point in time is required."})
	} else {
		ok("binlog", "Binary log is on", "log_bin = ON, binlog_format = "+assessStr(settings["binlog_format"])+".")
		if has(settings, "binlog_expire_logs_seconds") || has(settings, "expire_logs_days") {
			secs := assessNum(settings["binlog_expire_logs_seconds"])
			if secs == 0 {
				secs = assessNum(settings["expire_logs_days"]) * 86400
			}
			switch {
			case secs == 0:
				add(customerDBFinding{ID: "binlog-retention", Title: "Binary logs are never purged", Severity: "low", Label: "verified",
					Evidence: "binlog_expire_logs_seconds = 0 and expire_logs_days = 0.", Impact: "Binary logs grow until the disk fills.",
					Action: "Set binlog_expire_logs_seconds to cover the backup cycle plus a margin (for example 7 days)."})
			case secs < 3*86400:
				add(customerDBFinding{ID: "binlog-retention", Title: "Short binary log retention", Severity: "low", Label: "verified",
					Evidence: "Binary logs are kept " + assessDuration(secs) + ".",
					Impact:   "Point-in-time recovery only reaches back this far; an older backup cannot be rolled forward.",
					Action:   "Keep binary logs at least as long as the interval between full backups."})
			default:
				ok("binlog-retention", "Binary log retention", "Binary logs are kept "+assessDuration(secs)+".")
			}
		}
	}
	if assessNum(settings["slow_query_log"]) == 0 {
		add(customerDBFinding{ID: "slowlog-off", Title: "Slow query log is off", Severity: "info", Label: "verified",
			Evidence: fmt.Sprintf("slow_query_log = OFF (long_query_time = %s s)", assessStr(settings["long_query_time"])),
			Impact:   "Slow statements are still timed in performance_schema, but are not written to a log file.",
			Action:   "Optional: switch it on with a sensible long_query_time (for example 1 s)."})
	}
	if cs := assessStr(settings["character_set_server"]); cs != "" && cs != "utf8mb4" {
		add(customerDBFinding{ID: "charset", Title: "Server character set is not utf8mb4", Severity: "low", Label: "verified",
			Evidence: "character_set_server = " + cs, Impact: "Some characters (for example emoji) cannot be stored correctly.",
			Action: "Plan a move to utf8mb4."})
	} else if cs == "utf8mb4" {
		ok("charset", "Character set is utf8mb4", "character_set_server = utf8mb4.")
	}
	if bp := assessNum(settings["innodb_buffer_pool_size_mb"]); bp > 0 && dataMB+indexMB > bp {
		add(customerDBFinding{ID: "bufferpool", Title: "Data is larger than the InnoDB buffer pool", Severity: "medium", Label: "verified",
			Evidence: fmt.Sprintf("Data and indexes %.1f MB; buffer pool %.0f MB.", dataMB+indexMB, bp),
			Impact:   "Not all data can be held in memory; reads may go to disk.",
			Action:   "Review the buffer pool size against the memory available (memory itself is not visible to RunShore)."})
	} else if bp > 0 {
		ok("bufferpool", "Data fits in the InnoDB buffer pool", fmt.Sprintf("Data and indexes %.2f MB; buffer pool %.0f MB.", dataMB+indexMB, bp))
	}
	if rst := strings.ToUpper(assessStr(settings["require_secure_transport"])); rst == "OFF" || rst == "0" {
		if has(server, "this_connection_tls") && assessNum(server["this_connection_tls"]) == 0 {
			add(customerDBFinding{ID: "tls", Title: "Connections are not encrypted", Severity: "medium", Label: "observed",
				Evidence: "require_secure_transport = OFF, and RunShore's own connection was not encrypted.",
				Impact:   "Passwords and data cross the network in clear text.",
				Action:   "Enable TLS on the server and set require_secure_transport = ON once the applications connect with TLS."})
		} else {
			add(customerDBFinding{ID: "tls", Title: "Unencrypted connections are allowed", Severity: "low", Label: "verified",
				Evidence: "require_secure_transport = OFF (have_ssl = " + assessStr(settings["have_ssl"]) + "; RunShore's own connection used TLS).",
				Impact:   "An application can still connect without encryption.",
				Action:   "Confirm the applications use TLS, then set require_secure_transport = ON."})
		}
	} else if rst == "ON" || rst == "1" {
		ok("tls", "Encrypted connections are required", "require_secure_transport = ON.")
	}

	// ---- schema
	var nonInno []string
	tableRows := map[string]float64{}
	for _, t := range assessList(inv["largest_tables"]) {
		if e := assessStr(t["engine"]); e != "" && e != "InnoDB" {
			nonInno = append(nonInno, assessStr(t["schema"])+"."+assessStr(t["table"])+" ("+e+")")
		}
		name := strings.ToLower(assessStr(t["table"]))
		if r, seen := tableRows[name]; !seen || assessNum(t["rows_est"]) > r {
			tableRows[name] = assessNum(t["rows_est"])
		}
	}
	if len(nonInno) > 0 {
		add(customerDBFinding{ID: "non-innodb", Title: "Tables not using InnoDB", Severity: "medium", Label: "verified",
			Evidence: strings.Join(nonInno, ", "), Impact: "No transactions or crash recovery for these tables; table-level locking.",
			Action: "Convert to InnoDB unless there is a specific reason not to."})
	} else if len(assessList(inv["largest_tables"])) > 0 {
		ok("innodb", "All tables use InnoDB", fmt.Sprintf("%s checked.", assessCount(len(assessList(inv["largest_tables"])), "table", "tables")))
	}
	if noPK := assessList(inv["tables_without_primary_key"]); len(noPK) > 0 {
		var names []string
		big := false
		for _, t := range noPK {
			names = append(names, fmt.Sprintf("%s.%s (%.0f rows)", assessStr(t["schema"]), assessStr(t["table"]), assessNum(t["rows_est"])))
			if assessNum(t["rows_est"]) > 100000 {
				big = true
			}
		}
		sev := "medium"
		if big {
			sev = "high"
		}
		add(customerDBFinding{ID: "no-pk", Title: assessCount(len(noPK), "table without a primary key", "tables without a primary key"), Severity: sev, Label: "verified",
			Evidence: assessShorten(strings.Join(names, ", "), 300), Impact: "Slows replication and some queries; makes row-level fixes harder.",
			Action: "Add a primary key to each table."})
	} else if tables > 0 {
		ok("pk", "Every table has a primary key", assessCount(tables, "table", "tables")+" checked.")
	}

	// ---- accounts (names and yes/no flags only; never password hashes)
	if accountsKnown {
		var admins, remoteRoot, noPass []string
		anon := false
		for _, item := range accounts {
			u := assessObj(item)
			user, host := assessStr(u["user"]), assessStr(u["host"])
			id := "'" + user + "'@'" + host + "'"
			locked := assessStr(u["locked"]) == "Y"
			if user == "" {
				anon = true
				add(customerDBFinding{ID: "anon-account", Title: "Anonymous account present", Severity: "high", Label: "verified",
					Evidence: "Account ''@" + host, Impact: "Anyone can log in without a user name.", Action: "Remove the anonymous account."})
			}
			if locked {
				continue
			}
			if u["no_password"] == true {
				noPass = append(noPass, id)
			}
			local := host == "localhost" || host == "127.0.0.1" || host == "::1"
			if user == "root" && !local {
				remoteRoot = append(remoteRoot, id)
			}
			if (u["super"] == true || u["grant"] == true) && !assessSystemAccounts[user] && !(user == "root" && local) {
				admins = append(admins, id)
			}
		}
		if len(noPass) > 0 {
			add(customerDBFinding{ID: "no-password", Title: assessCount(len(noPass), "account without a password", "accounts without a password"), Severity: "high", Label: "verified",
				Evidence: strings.Join(noPass, ", "), Impact: "Anyone who can reach the server can log in as this account.",
				Action: "Set a password or lock the account (ALTER USER ... ACCOUNT LOCK)."})
		}
		if len(remoteRoot) > 0 {
			add(customerDBFinding{ID: "remote-root", Title: "root can log in from other hosts", Severity: "medium", Label: "verified",
				Evidence: strings.Join(remoteRoot, ", "), Impact: "The most powerful account is exposed to the network.",
				Action: "Limit root to localhost; use named administrator accounts for remote work."})
		}
		if len(admins) > 0 {
			add(customerDBFinding{ID: "admin-accounts", Title: assessCount(len(admins), "application or user account with administrator rights", "application or user accounts with administrator rights"), Severity: "medium", Label: "verified",
				Evidence: assessShorten(strings.Join(admins, ", "), 300) + " (SUPER or GRANT OPTION).",
				Impact:   "A leaked password for one of these gives full control of the server.",
				Action:   "Give each account only the rights it needs; keep administrator rights to named DBA accounts."})
		}
		if !anon && len(noPass) == 0 && len(remoteRoot) == 0 && len(admins) == 0 {
			ok("accounts", "Accounts", fmt.Sprintf("%s checked: no anonymous or password-less accounts; administrator rights only for root@localhost and system accounts.", assessCount(len(accounts), "account", "accounts")))
		}
	}

	// ---- activity
	before, after := assessObj(act["status_before"]), assessObj(act["status_after"])
	interval := assessNum(act["interval_s"])
	if interval <= 0 {
		interval = 5
	}
	if maxConn := assessNum(settings["max_connections"]); maxConn > 0 {
		peak := assessNum(after["Max_used_connections"])
		if peak/maxConn >= 0.8 {
			add(customerDBFinding{ID: "connections", Title: "Peak connections close to the limit", Severity: "high", Label: "observed",
				Evidence: fmt.Sprintf("Peak %.0f of max_connections %.0f.", peak, maxConn),
				Impact:   "New connections will be refused when the limit is reached.",
				Action:   "Raise max_connections or use connection pooling in the application."})
		} else if has(after, "Max_used_connections") {
			ok("connections", "Connection use", fmt.Sprintf("Peak %.0f of max_connections %.0f since the server started.", peak, maxConn))
		}
	}
	if lw := assessNum(after["Innodb_row_lock_waits"]) - assessNum(before["Innodb_row_lock_waits"]); lw > 0 || assessNum(act["lock_waits_now"]) > 0 {
		add(customerDBFinding{ID: "lock-waits", Title: "Row lock waits seen", Severity: "medium", Label: "observed",
			Evidence: fmt.Sprintf("%.0f row lock waits during the %.0f s reading; %.0f waiting at the time.", lw, interval, assessNum(act["lock_waits_now"])),
			Impact:   "Transactions block each other; response times rise under load.",
			Action:   "Find the blocking statements (performance_schema.data_lock_waits) and shorten their transactions."})
	} else if has(after, "Innodb_row_lock_waits") {
		ok("lock-waits", "No row lock waits", fmt.Sprintf("None during the %.0f s reading and none waiting at the time.", interval))
	}
	if act["replica"] == true && assessNum(act["replica_lag_s"]) > 30 {
		add(customerDBFinding{ID: "replica-lag", Title: "Replica is behind its source", Severity: "high", Label: "observed",
			Evidence: fmt.Sprintf("Seconds behind source: %.0f.", assessNum(act["replica_lag_s"])),
			Impact:   "Reads from the replica return old data; failover would lose recent changes.",
			Action:   "Check replication throughput and the replica's resources."})
	}
	if tmp, disk := assessNum(after["Created_tmp_tables"]), assessNum(after["Created_tmp_disk_tables"]); has(after, "Created_tmp_tables") && tmp > 0 {
		if tmp >= 1000 && disk/tmp > 0.25 {
			add(customerDBFinding{ID: "tmp-disk", Title: "Many temporary tables go to disk", Severity: "low", Label: "observed",
				Evidence: fmt.Sprintf("%.0f of %.0f internal temporary tables (%.0f%%) were written to disk since the server started.", disk, tmp, 100*disk/tmp),
				Impact:   "Sorting and grouping queries are slower than they need to be.",
				Action:   "Find the statements that create them (performance_schema, SUM_CREATED_TMP_DISK_TABLES) and index or rewrite them; review tmp_table_size."})
		} else {
			ok("tmp-disk", "Temporary tables", fmt.Sprintf("%.0f of %.0f internal temporary tables went to disk since the server started.", disk, tmp))
		}
	}
	redoCap := assessNum(settings["innodb_redo_log_capacity"])
	if redoCap == 0 {
		redoCap = assessNum(settings["innodb_log_file_size"]) * math.Max(assessNum(settings["innodb_log_files_in_group"]), 1)
	}
	if written := assessNum(after["Innodb_os_log_written"]) - assessNum(before["Innodb_os_log_written"]); redoCap > 0 && has(after, "Innodb_os_log_written") && written > 0 {
		perHour := written / interval * 3600
		ev := fmt.Sprintf("Redo log %.0f MB; writes %.1f KB/s during the %.0f s reading (about %.0f MB per hour).", redoCap/1048576, written/interval/1024, interval, perHour/1048576)
		if redoCap < perHour {
			add(customerDBFinding{ID: "redo-size", Title: "Redo log holds less than an hour of writes", Severity: "low", Label: "observed",
				Evidence: ev + " Measured over a short window; peak write rates may differ.",
				Impact:   "Frequent checkpoints flush pages early, which adds disk writes under load.",
				Action:   "Size innodb_redo_log_capacity to hold about an hour of peak writes."})
		} else {
			ok("redo-size", "Redo log size", ev)
		}
	} else if redoCap > 0 && has(after, "Innodb_os_log_written") {
		gap(customerDBFinding{ID: "gap-redo", Title: "Redo log size against the write rate", Severity: "info", Label: "observed",
			Evidence: fmt.Sprintf("Not measured: no writes during the %.0f s reading (redo log %.0f MB).", interval, redoCap/1048576),
			Impact:   "Whether the redo log is large enough for peak writes is unknown.",
			Action:   "Assess again while the application is busy."})
	}

	stmts := map[string]map[string]any{}
	for _, key := range []string{"top_by_time", "top_by_count"} {
		for _, q := range assessList(act[key]) {
			stmts[assessStr(q["digest"])] = q
		}
	}
	keys := make([]string, 0, len(stmts))
	for k := range stmts {
		keys = append(keys, k)
	}
	sort.Strings(keys)

	var noIdx, noIdxSmall, heavy, slowWrites []string
	for _, d := range keys {
		q := stmts[d]
		runs := assessNum(q["count"])
		if n := assessNum(q["no_index_used"]); n > 0 {
			perRun := 0.0
			if runs > 0 {
				perRun = assessNum(q["rows_examined"]) / runs
			}
			small := perRun < 1000
			names := assessTablesIn(d)
			for _, t := range names {
				if r, known := tableRows[t]; !known || r >= 10000 {
					small = false
				}
			}
			if len(names) == 0 {
				small = false
			}
			line := fmt.Sprintf("%s (%.0f runs, %.0f rows read per run)", assessShorten(d, 90), n, perRun)
			if small {
				noIdxSmall = append(noIdxSmall, line)
			} else {
				noIdx = append(noIdx, line)
			}
		}
		if sent, read := assessNum(q["rows_sent"]), assessNum(q["rows_examined"]); sent > 0 && runs >= 10 && read/sent > 100 {
			heavy = append(heavy, fmt.Sprintf("%s (%.0f rows read per row returned)", assessShorten(d, 90), read/sent))
		}
		up := strings.ToUpper(strings.TrimSpace(d))
		isWrite := strings.HasPrefix(up, "INSERT") || strings.HasPrefix(up, "UPDATE") || strings.HasPrefix(up, "DELETE") || strings.HasPrefix(up, "REPLACE")
		if isWrite && assessNum(q["avg_ms"]) > 50 && runs >= 5 {
			slowWrites = append(slowWrites, fmt.Sprintf("%s: %.0f ms average over %.0f runs", assessShorten(d, 70), assessNum(q["avg_ms"]), runs))
		}
	}
	if len(noIdx) > 0 {
		add(customerDBFinding{ID: "no-index", Title: assessCount(len(noIdx), "statement shape runs without an index", "statement shapes run without an index"), Severity: "low", Label: "observed",
			Evidence: assessShorten(strings.Join(noIdx, "; "), 400),
			Impact:   "These read many rows or larger tables; the cost grows with the data.",
			Action:   "Review each statement: add an index or change the query."})
	}
	if len(noIdxSmall) > 0 {
		add(customerDBFinding{ID: "no-index-small", Title: assessCount(len(noIdxSmall), "statement shape scans a small table", "statement shapes scan small tables"), Severity: "info", Label: "observed",
			Evidence: assessShorten(strings.Join(noIdxSmall, "; "), 400),
			Impact:   "Harmless at today's size (MySQL scans small tables on purpose); worth a look if these tables grow past about 10,000 rows.",
			Action:   "No action now; re-assess as the data grows."})
	}
	if len(heavy) > 0 {
		add(customerDBFinding{ID: "rows-ratio", Title: "Statements reading far more rows than they return", Severity: "medium", Label: "observed",
			Evidence: assessShorten(strings.Join(heavy, "; "), 400), Impact: "Wasted reads; CPU and I/O load out of proportion to the result.",
			Action: "Add a suitable index or rewrite the query."})
	} else if len(stmts) > 0 {
		ok("rows-ratio", "Statements read in proportion to what they return", "No frequent statement reads more than 100 rows per row returned.")
	}
	flushTrx, syncBin := assessStr(settings["innodb_flush_log_at_trx_commit"]), assessStr(settings["sync_binlog"])
	durability := ""
	if flushTrx != "" {
		durability = "Settings: innodb_flush_log_at_trx_commit = " + flushTrx
		if syncBin != "" {
			durability += ", sync_binlog = " + syncBin
		}
		if flushTrx == "1" && (syncBin == "" || syncBin == "1") {
			durability += " (the safest values, and the slowest: every commit waits for the disk)."
		} else {
			durability += " (relaxed: faster commits, but recent transactions can be lost in a crash)."
		}
	}
	if len(slowWrites) > 0 {
		var ioWaits []string
		for _, w := range assessList(act["waits"]) {
			e := assessStr(w["event"])
			if strings.Contains(e, "innodb_log_file") || strings.Contains(e, "sql/binlog") || strings.Contains(e, "innodb_dblwr") {
				ioWaits = append(ioWaits, fmt.Sprintf("%s %.1f s", strings.TrimPrefix(e, "wait/io/file/"), assessNum(w["total_s"])))
			}
		}
		ev := strings.Join(slowWrites, "; ") + "."
		if len(ioWaits) > 0 {
			ev += " Top write waits: " + strings.Join(ioWaits, ", ") + "."
		}
		if durability != "" {
			ev += " " + durability
		}
		add(customerDBFinding{ID: "slow-commits", Title: "Single-row writes are slow (commit / storage latency)", Severity: "medium", Label: "observed",
			Evidence: assessShorten(ev, 700),
			Impact:   "Every write waits for the disk to confirm it. Page saves and admin actions slow down as traffic grows.",
			Action:   "Check the storage first (faster disk, no shared or virtual-disk contention). Relaxing innodb_flush_log_at_trx_commit or sync_binlog trades durability for speed: the customer's decision. For WordPress, an object cache keeps transient writes out of MySQL."})
	} else if durability != "" {
		ok("durability", "Commit durability", durability)
	}

	// ---- gaps: what RunShore could not see
	gap(customerDBFinding{ID: "gap-host", Title: "Host CPU and memory", Severity: "info", Label: "not verifiable",
		Evidence: "Not visible over a database connection.", Impact: "Resource findings are limited to what MySQL reports.",
		Action: "Install a PMM client on the customer host (push direction) or provide the cloud provider's metrics."})
	gap(customerDBFinding{ID: "gap-backup", Title: "Backups and recovery", Severity: "info", Label: "not verifiable",
		Evidence: "Backup schedules and restore tests are not visible from the database.", Impact: "Recovery capability is unknown.",
		Action: "Ask the customer for backup schedules and the date and result of the last restore test (customer-supplied)."})
	gap(customerDBFinding{ID: "gap-ha", Title: "High availability and failover", Severity: "info", Label: "not verifiable",
		Evidence: fmt.Sprintf("This server reports replica = %v; other servers and failover tooling are not visible.", act["replica"] == true),
		Impact:   "Resilience to a server failure is unknown.", Action: "Ask the customer how failover works and when it was last tested."})
	gap(customerDBFinding{ID: "gap-questionnaire", Title: "Business context", Severity: "info", Label: "customer-supplied",
		Evidence: "Questionnaire not yet completed.", Impact: "Findings are not yet ranked by business importance.",
		Action: "Collect critical applications, peak hours, service levels and growth plans."})
	if !accountsKnown {
		gap(customerDBFinding{ID: "gap-accounts", Title: "Accounts", Severity: "info", Label: "not verifiable",
			Evidence: "The monitoring account cannot read mysql.user.", Impact: "Account checks were skipped.",
			Action: "Optional: GRANT SELECT ON mysql.user to the monitoring account."})
	}
	if since, err := time.Parse("2006-01-02 15:04:05", assessStr(act["statistics_since"])); err == nil {
		if coll, err2 := time.Parse(time.RFC3339, assessStr(act["collected_at"])); err2 == nil && coll.Sub(since) < 24*time.Hour {
			ev := fmt.Sprintf("Statistics cover about %s (since %s).", assessDuration(coll.Sub(since).Seconds()), assessStr(act["statistics_since"]))
			if uptime > 0 && uptime < 86400 {
				ev += " The server was restarted " + assessDuration(uptime) + " before discovery; a restart clears the statistics."
			}
			gap(customerDBFinding{ID: "gap-window", Title: "Short statistics window", Severity: "info", Label: "observed",
				Evidence: ev,
				Impact:   "Busy periods may not be included; findings reflect a short sample.",
				Action:   "Let statistics collect for several days, including peak hours, then assess again."})
		}
	}

	sort.SliceStable(a.Findings, func(i, j int) bool {
		return severityRank[a.Findings[i].Severity] < severityRank[a.Findings[j].Severity]
	})
	high, medium, low, info := 0, 0, 0, 0
	for _, f := range a.Findings {
		switch f.Severity {
		case "high":
			high++
		case "medium":
			medium++
		case "low":
			low++
		default:
			info++
		}
		if (f.Severity == "high" || f.Severity == "medium") && len(a.Actions) < 3 {
			first := f.Action
			if i := strings.Index(first, ". "); i > 0 {
				first = first[:i+1]
			}
			a.Actions = append(a.Actions, f.Title+": "+first)
		}
	}
	var gapNames []string
	for _, g := range a.Gaps {
		if g.Label != "observed" {
			gapNames = append(gapNames, g.Title)
		}
	}
	if len(gapNames) > 0 {
		a.Actions = append(a.Actions, "Close the gaps RunShore cannot see: "+strings.Join(gapNames, ", ")+".")
	}
	switch {
	case high > 0:
		a.Status = "red"
	case medium > 0:
		a.Status = "amber"
	default:
		a.Status = "green"
	}
	a.Summary = fmt.Sprintf("%s: %d high, %d medium, %d low, %d for information. %s fine. %s could not be seen.",
		assessCount(len(a.Findings), "finding", "findings"), high, medium, low, info,
		assessCount(len(a.Passed), "check", "checks"), assessCount(len(a.Gaps), "item", "items"))
	a.QueriesRun = []string{
		"SELECT VERSION(); SHOW GRANTS FOR CURRENT_USER(); SELECT @@performance_schema",
		"Server settings: SELECT @@innodb_buffer_pool_size, @@max_connections, @@character_set_server, @@slow_query_log, @@log_bin, @@binlog_format, @@innodb_flush_log_at_trx_commit, @@sql_mode, ...; performance_schema.global_variables (sync_binlog, binlog retention, redo log size, require_secure_transport, have_ssl)",
		"information_schema.tables, information_schema.statistics, information_schema.table_constraints (sizes, indexes, primary keys)",
		"SELECT user, host, account_locked, SUPER/GRANT yes-no, password set yes-no FROM mysql.user (never password hashes)",
		"performance_schema.events_statements_summary_by_digest (top statements, application statements only)",
		"SHOW GLOBAL STATUS (load, temporary table and redo counters, twice, 5 s apart)",
		"performance_schema.events_waits_summary_global_by_event_name, performance_schema.data_lock_waits",
		"performance_schema.replication_connection_status; SHOW REPLICA STATUS (only if it is a replica)",
	}
	return a
}

func customerDBAssessPath(root, name string) string {
	return filepath.Join(root, customerDBAssessDir, name+".json")
}

func saveCustomerDBAssessment(root string, a customerDBAssessment) error {
	path := customerDBAssessPath(root, a.Name)
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(a, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(data, '\n'), 0o600)
}

func loadCustomerDBAssessment(root, name string) (*customerDBAssessment, error) {
	data, err := os.ReadFile(customerDBAssessPath(root, name))
	if err != nil {
		return nil, err
	}
	var a customerDBAssessment
	if err := json.Unmarshal(data, &a); err != nil {
		return nil, err
	}
	return &a, nil
}
