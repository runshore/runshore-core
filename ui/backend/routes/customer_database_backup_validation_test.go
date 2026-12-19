package routes

import (
	"bytes"
	"compress/gzip"
	"testing"
)

func gzipCustomerMySQLDumpForTest(t *testing.T, dump string) []byte {
	t.Helper()
	var out bytes.Buffer
	zw := gzip.NewWriter(&out)
	if _, err := zw.Write([]byte(dump)); err != nil {
		t.Fatalf("write gzip fixture: %v", err)
	}
	if err := zw.Close(); err != nil {
		t.Fatalf("close gzip fixture: %v", err)
	}
	return out.Bytes()
}

func TestValidateCustomerMySQLBackup(t *testing.T) {
	t.Run("rejects completion marker only", func(t *testing.T) {
		data := gzipCustomerMySQLDumpForTest(t, "-- Dump completed on 2026-12-04 14:50:39\n")
		if err := validateCustomerMySQLBackup(bytes.NewReader(data)); err == nil {
			t.Fatal("expected schema-free dump to be rejected")
		}
	})

	t.Run("accepts table schema and data", func(t *testing.T) {
		dump := "CREATE TABLE `wp_options` (`option_id` bigint NOT NULL);\nINSERT INTO `wp_options` VALUES (1);\n"
		data := gzipCustomerMySQLDumpForTest(t, dump)
		if err := validateCustomerMySQLBackup(bytes.NewReader(data)); err != nil {
			t.Fatalf("expected a schema-bearing dump to pass: %v", err)
		}
	})

	t.Run("accepts a view definition", func(t *testing.T) {
		data := gzipCustomerMySQLDumpForTest(t, "CREATE VIEW `wp_view` AS SELECT 1;\n")
		if err := validateCustomerMySQLBackup(bytes.NewReader(data)); err != nil {
			t.Fatalf("expected a view-bearing dump to pass: %v", err)
		}
	})

	t.Run("rejects invalid gzip", func(t *testing.T) {
		if err := validateCustomerMySQLBackup(bytes.NewReader([]byte("not gzip"))); err == nil {
			t.Fatal("expected invalid gzip to be rejected")
		}
	})

	t.Run("checks gzip trailer after schema", func(t *testing.T) {
		data := gzipCustomerMySQLDumpForTest(t, "CREATE TABLE `wp_options` (`option_id` bigint NOT NULL);\n")
		data[len(data)-8] ^= 0xff
		if err := validateCustomerMySQLBackup(bytes.NewReader(data)); err == nil {
			t.Fatal("expected corrupted gzip trailer to be rejected")
		}
	})
}
