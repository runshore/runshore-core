package uk.co.runshore.sybase;

import java.io.IOException;
import java.io.Reader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Properties;
import java.util.Set;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Profile;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * GET /api/workload: the state of the Customer Orders workload, for the
 * homepage and for runshore_apps.sh.
 *
 * The workload runs as its own process (profile "workload") and writes its
 * state to a small properties file (runshore.workload.status-file). This
 * controller only reads that file; it never starts or stops anything and
 * does not touch the database. "running" is true only when the file says the
 * workload is active AND the process with that PID is still alive, so a
 * workload that was killed is never shown as running.
 */
@RestController
@RequestMapping("/api")
@Profile("!workload")
public class WorkloadStatusController {

    private static final Set<String> ACTIVE_STATES = Set.of("STARTING", "RUNNING", "STOPPING");

    private final Path statusFile;

    public WorkloadStatusController(
            @Value("${runshore.workload.status-file:${user.home}/.runshore-apps/sybasejava-workload.status}")
            String statusFile) {
        this.statusFile = Path.of(statusFile);
    }

    @GetMapping("/workload")
    public Map<String, Object> workload() {
        Map<String, Object> result = new LinkedHashMap<>();
        if (!Files.isRegularFile(statusFile)) {
            result.put("state", "NEVER_RUN");
            result.put("running", false);
            return result;
        }
        Properties p = new Properties();
        try (Reader reader = Files.newBufferedReader(statusFile, StandardCharsets.UTF_8)) {
            p.load(reader);
        } catch (IOException exception) {
            result.put("state", "UNKNOWN");
            result.put("running", false);
            result.put("error", "status file unreadable");
            return result;
        }
        for (String key : p.stringPropertyNames()) {
            result.put(key, p.getProperty(key));
        }
        String state = p.getProperty("state", "UNKNOWN");
        boolean alive = false;
        try {
            long pid = Long.parseLong(p.getProperty("pid", "-1"));
            alive = ProcessHandle.of(pid).map(ProcessHandle::isAlive).orElse(false);
        } catch (NumberFormatException ignored) {
            alive = false;
        }
        boolean running = ACTIVE_STATES.contains(state) && alive;
        if (ACTIVE_STATES.contains(state) && !alive) {
            result.put("state", "STOPPED");
            result.put("note", "process no longer running (last recorded state " + state + ")");
        }
        result.put("running", running);
        return result;
    }
}
