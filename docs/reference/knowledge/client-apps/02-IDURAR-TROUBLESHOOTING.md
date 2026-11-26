# IDURAR ERP/CRM + RunShore MongoDB/PSMDB — Troubleshooting and Solutions

**Tags:** `idurar` `mongodb` `psmdb` `replica-set` `mongosh` `node` `npm` `dotenv` `mongoose` `27018`  
**Evidence window:** 3–6 November 2026

## 1. Working design

IDURAR is a client application connected to the RunShore-managed MongoDB Percona Server for MongoDB replica set.

- Kubernetes context: `minikube`.
- MongoDB namespace: `mongodb`.
- Replica set: `rs0`.
- MongoDB port: 27017.
- Database: `idurar`.
- Application database user: `idurar`.
- Required application permission: `readWrite` on `idurar` only.
- Mac-side forward: `127.0.0.1:27018` to the current MongoDB primary.
- Backend: Node.js on port `8888`.
- Frontend: Vite on port `3000`.
- IDURAR release investigated: `4.1.0`.
- Required runtime observed from package engine checks: Node `20.9.0`, npm `10.2.4`.

The backend must not be started before MongoDB connectivity is established. The backend exits if it cannot connect to MongoDB.

## 2. Problem: wrong Node.js/npm versions prevent IDURAR 4.1.0 installation

**Observed error:** the installer rejected Node `v24.11.0` because IDURAR 4.1.0 requires Node `v20.9.0`. At that point npm was `11.6.2`; the required npm version was `10.2.4`.

**Cause:** the interactive shell had switched to newer runtime versions than the project's pinned requirements.

**Solution:** use NVM to select the required runtime and install the matching npm version:

```bash
nvm install 20.9.0
nvm use 20.9.0
npm install -g npm@10.2.4
node --version
npm --version
```

Expected versions:

```text
v20.9.0
10.2.4
```

The installer then proceeded past the engine check and checked out a pinned source commit for the release. The pinned commit was `012f39a43bdb899c9337fe76797f25357d473ff4` in the recorded run.

**Prevention:** setup/controller scripts should select the required NVM runtime explicitly rather than trusting whichever Node version happens to be active in the terminal.

## 3. Problem: MongoDB user creation failed during early setup attempts

**Symptoms/findings:** early attempts to create the IDURAR user did not complete. The setup was changed to improve authentication checks, use a JavaScript script on stdin, capture full diagnostics and only update the backend `.env` after user creation had been positively verified.

**Solution implemented in the controller:**

1. Discover the current primary rather than assuming a fixed pod or IP.
2. Read administrator credentials from Kubernetes Secret `mongodb-psmdb-db-secrets`, keys `MONGODB_USER_ADMIN_USER` and `MONGODB_USER_ADMIN_PASSWORD`.
3. Pass the MongoDB JavaScript script and credentials through stdin/environment handling rather than printing or embedding passwords in command arguments.
4. Authenticate explicitly against the `admin` database and check `auth.ok === 1`.
5. Select database `idurar`.
6. Create the `idurar` user if absent; otherwise update it in a controlled way.
7. Assign only `{ role: "readWrite", db: "idurar" }`.
8. Verify the user exists and print a non-secret success marker: `RESULT user idurar ready`.
9. If the command fails or the marker is absent, stop before changing `backend/.env`.

Corrected JavaScript logic recorded in the repair:

```javascript
const auth = db.getSiblingDB("admin").auth(U, P);
if (!auth || auth.ok !== 1) {
  print("ERROR admin authentication failed");
  quit(1);
}

const d = db.getSiblingDB("idurar");
if (d.getUser("idurar")) {
  d.updateUser("idurar", {
    pwd: PW,
    roles: [{ role: "readWrite", db: "idurar" }]
  });
} else {
  d.createUser({
    user: "idurar",
    pwd: PW,
    roles: [{ role: "readWrite", db: "idurar" }]
  });
}

if (!d.getUser("idurar")) {
  print("ERROR user verification failed");
  quit(1);
}
print("RESULT user idurar ready");
```

This is a reference pattern, not a reason to paste credentials into a terminal. Keep all actual secret values out of Ask AI.

## 4. Problem: `mongosh` returned `ECONNREFUSED 127.0.0.1:27017` inside a MongoDB pod

**Observed symptom:** this invocation returned `MongoNetworkError: connect ECONNREFUSED 127.0.0.1:27017`:

```bash
kubectl exec -i -n mongodb mongodb-psmdb-db-rs0-1 -c mongod -- \
  mongosh --quiet mongodb://localhost:27017/admin
```

**Conflicting diagnostic evidence:** subsequent inspection showed the `mongod` process running with `--bind_ip_all --auth --port=27017`, and `/proc/net/tcp` showed port 27017 in LISTEN state (`00000000:6989`, state `0A`). The pod was observed `4/4 Running` but had restarted eight times.

**Status: CONFIRMED — DIAGNOSED, ROOT CAUSE NOT ESTABLISHED.** The evidence does not prove why that particular loopback connection was refused. Do not record this as a solved MongoDB outage or assume MongoDB was stopped.

**Correct troubleshooting response:**

- Check all MongoDB pod readiness and restart counts.
- Inspect Services, selectors, Endpoints and EndpointSlices.
- Determine the current replica-set primary from MongoDB/Kubernetes state.
- Distinguish a pod IP, stable Service endpoint, replica-set primary, and Mac-side port-forward endpoint.
- Test connectivity to the actual discovered endpoint.
- Do not hard-code the observed pod IP `10.244.2.129`; it is transient.
- Do not assume a suggested DNS name such as `mongodb-psmdb-db-rs0.mongodb.svc.cluster.local` exists without verifying the actual Service.

The later controller design used a primary-aware forwarding mechanism for the Mac-hosted application. Do not attribute that design to a confirmed explanation for the earlier in-pod loopback refusal.

## 5. Problem: port-forward remains attached to an old MongoDB primary after failover

**Observed design defect:** an older forward could keep the local port occupied after MongoDB primary changed, preventing the new forward from binding.

**Solution:** use the RunShore MongoDB forwarding keeper. The documented design forwards `127.0.0.1:27018` to the current primary, checks the primary periodically (recorded interval: 20 seconds), and moves the forward after a failover. It must detect and clean up its own stale forwarding process before starting the replacement.

**Verification:** check that local port 27018 is listening, that the forward targets the current primary, and that the application can authenticate using the URI configured in the backend.

Do not kill arbitrary processes holding the port. Confirm the PID belongs to the RunShore forward before stopping it.

## 6. Problem: MongoDB application permissions must not be overly broad

**Design requirement:** IDURAR has its own database and application account. The user must not have MongoDB cluster administrator privileges or access to other application databases.

**Solution:** database `idurar`; user `idurar`; role `readWrite` on database `idurar` only. Verify effective roles after creation/update. Do not grant cluster-wide admin roles.

## 7. Problem: backend connection string or `.env` handling is unsafe/inconsistent

**Expected DATABASE shape:**

```text
mongodb://idurar:<password>@127.0.0.1:27018/idurar?authSource=idurar&directConnection=true
```

The password above is a placeholder, not a real credential. The `authSource=idurar` setting matches the database where the user is created. `directConnection=true` is used for the documented local single-endpoint port-forward arrangement.

**Solution:**

- Back up `backend/.env` before modification.
- Preserve an existing `JWT_SECRET`; generate one only on first setup if absent.
- Write or update only the `DATABASE` setting and preserve unrelated entries.
- Set file permissions to `600`.
- Do not print the connection string or password.
- Keep the password in the protected `.env` file, not in scripts, logs or knowledge documents.

## 8. Problem: npm dependencies were incomplete or an existing `node_modules` folder was assumed healthy

**Solution implemented in the controller:**

1. Run `npm install --no-audit --no-fund` in both `backend/` and `frontend/`.
2. Capture full output in `~/.runshore-apps/idurar-npm-backend.log` and `idurar-npm-frontend.log`.
3. If the ordinary install fails, retry with `--ignore-scripts` and append the retry output to the same log.
4. Verify actual module loading rather than merely checking that `node_modules` exists.

Backend verification:

```bash
node -e 'require("dotenv"); require("mongoose");'
```

Frontend verification:

```bash
node -e 'require("vite"); require("react"); require("react-dom");'
```

**Caveat:** `--ignore-scripts` skips package lifecycle scripts. The recorded repair explicitly noted that some optional features, such as a PDF tool's browser download/setup, may not work until the corresponding package setup step is completed. Do not report all optional functionality as verified merely because Node dependencies load.

## 9. Problem: IDURAR's initial setup can create duplicate defaults on reruns

**Solution:** before running `npm run setup`, check whether the IDURAR administrator/default setup records already exist. Run the setup only when the admin count is zero. If one or more administrators already exist, do not repeat initial provisioning. Do not reset application records to fix a connection problem.

The repaired controller captures setup output in `~/.runshore-apps/idurar-setup.log`, checks the command exit status, and stops on failure rather than reporting the application as ready.

## 10. Start order and final validation

The correct dependency sequence is:

1. MongoDB cluster is Ready.
2. Discover current primary.
3. Start/verify the primary-aware local forward on 27018.
4. Verify IDURAR database user authentication.
5. Verify backend and frontend dependencies.
6. Run IDURAR's one-time setup only if needed.
7. Start backend on 8888.
8. Start frontend on 3000.
9. Verify both endpoints and complete a real application login/read/write test.

The backend exits if MongoDB is unreachable, so starting it before the database forward is ready creates a misleading application-start failure.

**Evidence caveat:** the retrieved early test plan stated the complete IDURAR flow was exercised with stand-ins, and not yet run on the Mac at that point. Later controller repairs and installation commands were recorded, but the evidence available here does not include a final complete Mac end-to-end validation transcript. Ask AI must ask for current `runshore_apps.sh status idurar` and sanitized logs rather than asserting that every IDURAR function is currently working.

## 11. Useful diagnostics

```bash
kubectl --context minikube get pods -n mongodb -o wide
kubectl --context minikube get svc -n mongodb
kubectl --context minikube get endpoints -n mongodb
kubectl --context minikube get endpointslices -n mongodb
lsof -nP -iTCP:27018 -sTCP:LISTEN
bash tools/client-apps/runshore_apps.sh status idurar
```

Use the actual current path from the launcher if the client-app refactor changed the directory structure.

## 12. Evidence and provenance

Based on MongoDB/IDURAR diagnostic notes and controller diffs dated 4 November 2026, Node/npm installation output dated 4 November 2026, client-app launcher notes, and the current week’s runtime design. The earlier `ECONNREFUSED` root cause and final Mac end-to-end status remain explicitly unconfirmed.
