/*
 * RunShore IDURAR workload (driven by workload.sh -- do not run by hand).
 *
 *   node workload.js run   <app_dir> <api_base> <minutes> <pause_ms> <stop_file>
 *   node workload.js count <app_dir>
 *   node workload.js clean <app_dir>
 *
 * Reuses the proven API calls of tools/idurar/idurar_crm_erp_load.js. Each cycle does
 * what an IDURAR user does, through IDURAR's own authenticated HTTP API:
 *   writes: a customer, a quote and an invoice for them; a payment on every 2 out of 3
 *           invoices (full -> "paid", part -> "partially"; the 3rd stays "unpaid");
 *           every 3rd cycle a recent quote is marked accepted or declined;
 *           the oldest workload bundles beyond KEEP are deleted (IDURAR soft-deletes),
 *           and soft-deleted workload records are purged so the database stays small.
 *   reads:  the four dashboard summaries, the invoice list and the new customer.
 * Everything it writes is tagged (customer e-mail rswl-idurar-...@runshore.test, quote and
 * invoice notes / payment ref RSWL-IDURAR-...), so "clean" removes only workload records.
 *
 * Login without a password: like IDURAR's own login (authUser.js) it signs a session token
 * with the app's JWT_SECRET for the first administrator and adds it to that admin's
 * loggedSessions; on exit it removes it again, like IDURAR's logout. The token, the
 * JWT secret and the database password are never printed.
 * Stops by itself at the time limit, when the stop file appears, on SIGTERM/SIGINT,
 * or after 10 failing cycles in a row (for example the MongoDB port-forward went away).
 */
'use strict';
const fs = require('fs');
const path = require('path');
const Module = require('module');
const crypto = require('crypto');

const MARKER = 'RSWL-IDURAR-';
const EMAIL_PREFIX = 'rswl-idurar-';
const KEEP = 30;          // workload bundles kept; older ones are deleted each cycle
const MAX_ERRS = 10;      // consecutive failing cycles before giving up
const PURGE_EVERY = 10;   // cycles between purges of soft-deleted workload records

const COMPANIES = ['Northwind Traders', 'Contoso Retail', 'Fabrikam Supplies', 'Tailspin Toys',
  'Adventure Works', 'Wide World Importers', 'Litware Systems', 'Proseware Ltd'];
const FIRST = ['Ada', 'Grace', 'Alan', 'Margaret', 'Dennis', 'Barbara', 'Ken', 'Radia', 'Edsger', 'Linus'];
const LAST = ['Lovelace', 'Hopper', 'Turing', 'Hamilton', 'Ritchie', 'Liskov', 'Thompson', 'Perlman', 'Dijkstra', 'Torvalds'];
const CITIES = ['London', 'Leeds', 'Bristol', 'Manchester', 'Glasgow', 'Cardiff', 'Belfast', 'Brighton'];
const PRODUCTS = ['Database health check', 'Backup review', 'Failover drill', 'Monitoring setup',
  'Query tuning', 'Capacity plan', 'Migration assessment', 'Support hours'];

const pick = (a) => a[crypto.randomInt(0, a.length)];
const ts = () => { const d = new Date(); const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`; };
const say = (m) => console.log(`${ts()} ${m}`);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const [mode, appDir, apiBaseArg, minutesArg, pauseArg, stopFile] = process.argv.slice(2);
if (!['run', 'count', 'clean'].includes(mode) || !appDir || !fs.existsSync(path.join(appDir, 'backend', 'package.json'))) {
  console.error('usage: node workload.js run|count|clean <app_dir> [api_base minutes pause_ms stop_file]');
  process.exit(2);
}
const BACKEND = path.join(appDir, 'backend');
const breq = Module.createRequire(path.join(BACKEND, 'package.json'));   // IDURAR's own packages
breq('dotenv').config({ path: path.join(BACKEND, '.env') });
breq('dotenv').config({ path: path.join(BACKEND, '.env.local') });
const mongoose = breq('mongoose');
const jwt = breq('jsonwebtoken');
const M = {};
for (const [name, rel] of [['Client', 'appModels/Client'], ['Quote', 'appModels/Quote'], ['Invoice', 'appModels/Invoice'],
  ['Payment', 'appModels/Payment'], ['Admin', 'coreModels/Admin'], ['AdminPassword', 'coreModels/AdminPassword']]) {
  M[name] = breq(path.join(BACKEND, 'src/models', rel));
}
const F = {   // tagged-record filters: only what this workload wrote
  clients: { email: { $regex: '^' + EMAIL_PREFIX } },
  quotes: { notes: { $regex: '^' + MARKER } },
  invoices: { notes: { $regex: '^' + MARKER } },
  payments: { ref: { $regex: '^' + MARKER } },
};
const liveCustomers = () => M.Client.countDocuments({ ...F.clients, removed: false });

async function connect() {
  if (!process.env.DATABASE) throw new Error('DATABASE is missing from backend/.env');
  await mongoose.connect(process.env.DATABASE, { serverSelectionTimeoutMS: 10000 });
}

async function purgeRemoved() {   // hard-delete soft-deleted workload records (keeps disk flat)
  let n = 0;
  // Orphans: workload customers left without a live invoice (a cycle or a trim that was cut short,
  // e.g. the connection dropped). The keep-30 rule counts invoices, so it would never reach them.
  const withInvoice = await M.Invoice.distinct('client', { ...F.invoices, removed: false });
  const orphans = await M.Client.find({ ...F.clients, removed: false, _id: { $nin: withInvoice },
    created: { $lt: new Date(Date.now() - 60000) } }).distinct('_id');   // older than 1 min: not this cycle's
  if (orphans.length) {
    n += (await M.Payment.deleteMany({ ...F.payments, client: { $in: orphans } })).deletedCount;
    n += (await M.Quote.deleteMany({ ...F.quotes, client: { $in: orphans } })).deletedCount;
    n += (await M.Client.deleteMany({ _id: { $in: orphans } })).deletedCount;
  }
  for (const [model, f] of [['Payment', 'payments'], ['Invoice', 'invoices'], ['Quote', 'quotes'], ['Client', 'clients']]) {
    n += (await M[model].deleteMany({ ...F[f], removed: true })).deletedCount;
  }
  return n;
}

async function main() {
  try { await connect(); } catch (e) { say('STOP cannot reach MongoDB: ' + e.message.replace(/\/\/[^@]*@/, '//****@') + ' (is the port-forward up?)'); process.exit(1); }

  if (mode === 'count') { console.log(await liveCustomers()); await mongoose.disconnect(); return; }
  if (mode === 'clean') {
    const c = {};
    for (const [model, f] of [['Payment', 'payments'], ['Invoice', 'invoices'], ['Quote', 'quotes'], ['Client', 'clients']]) {
      c[f] = (await M[model].deleteMany(F[f])).deletedCount;
    }
    say(`CLEAN removed workload records: customers=${c.clients} quotes=${c.quotes} invoices=${c.invoices} payments=${c.payments}`);
    await mongoose.disconnect(); return;
  }

  // ------------------------------------------------------------------ run
  const apiBase = (apiBaseArg || 'http://localhost:8888/api').replace(/\/$/, '');
  const minutes = Math.max(1, parseInt(minutesArg || '5', 10));
  const pause = Math.max(0, parseInt(pauseArg || '1000', 10));
  const end = Date.now() + minutes * 60000;
  let stopReason = '';
  process.on('SIGTERM', () => { stopReason = stopReason || 'stop requested (signal)'; });
  process.on('SIGINT', () => { stopReason = stopReason || 'stop requested (signal)'; });

  // Session, as IDURAR's login creates one (no password needed, nothing printed).
  if (!process.env.JWT_SECRET) { say('STOP JWT_SECRET is missing from backend/.env'); process.exit(1); }
  const admin = await M.Admin.findOne({ removed: false, enabled: true }).sort({ created: 1 });
  if (!admin) { say('STOP no IDURAR administrator -- run: runshore_apps.sh setup idurar'); process.exit(1); }
  const token = jwt.sign({ id: admin._id }, process.env.JWT_SECRET, { expiresIn: `${minutes + 15}m` });
  await M.AdminPassword.updateOne({ user: admin._id }, { $push: { loggedSessions: token } });
  const logout = async () => { try { await M.AdminPassword.updateOne({ user: admin._id }, { $pull: { loggedSessions: token } }); } catch (_) { /* best effort */ } };

  async function api(method, endpoint, body) {
    const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 30000);
    let res, text;
    try {
      res = await fetch(apiBase + endpoint, { method, signal: ctl.signal,
        headers: { Accept: 'application/json', Authorization: `Bearer ${token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
        body: body ? JSON.stringify(body) : undefined });
      text = await res.text();
    } catch (e) { throw new Error(`${method} ${endpoint}: backend not answering (${e.cause && e.cause.code || e.name})`); }
    finally { clearTimeout(t); }
    let p; try { p = text ? JSON.parse(text) : {}; } catch { p = { message: text.slice(0, 200) }; }
    if (!res.ok || p.success === false) throw new Error(`${method} ${endpoint} -> HTTP ${res.status}: ${p.message || ''}`);
    return p;
  }
  const idOf = (p, what) => { const id = p && p.result && (p.result._id || p.result.id); if (!id) throw new Error(`${what}: no id returned`); return String(id); };

  // Document numbers continue after the highest existing ones.
  const maxNum = async (Model) => Number(((await Model.findOne({}).sort({ number: -1 }).select('number').lean()) || {}).number || 0);
  const next = { quote: (await maxNum(M.Quote)) + 1, invoice: (await maxNum(M.Invoice)) + 1, payment: (await maxNum(M.Payment)) + 1 };
  const runId = new Date().toISOString().replace(/[-:T.Z]/g, '').slice(0, 14);

  const c = { cycles: 0, reads_ok: 0, customers: 0, quotes: 0, invoices: 0, payments: 0, updates: 0, deletes: 0, purged: 0, errors: 0 };
  let badInRow = 0;
  const recentQuotes = [];   // {id, items} of this run, for the every-3rd-cycle quote update
  const t0 = Date.now();
  say(`START minutes=${minutes} pause_ms=${pause} api=${apiBase} admin=${admin.email} keep=${KEEP} marker=${MARKER}${runId}`);
  c.purged += await purgeRemoved();   // leftovers from an earlier run that was cut short

  try {
    while (true) {
      if (!stopReason && stopFile && fs.existsSync(stopFile)) stopReason = 'stop requested (stop file)';
      if (!stopReason && Date.now() >= end) stopReason = `time limit reached (${minutes} min)`;
      if (stopReason) break;

      const n = ++c.cycles; let cycleErr = 0;
      const tag = `${MARKER}${runId}-${String(n).padStart(5, '0')}`;
      try {
        // ---- writes: customer -> quote -> invoice -> payment (2 out of 3)
        const company = pick(COMPANIES), first = pick(FIRST), last = pick(LAST), product = pick(PRODUCTS);
        const qty = crypto.randomInt(1, 6), price = crypto.randomInt(150, 1251), total = qty * price;
        const items = [{ itemName: product, description: `${product} for ${company}`, quantity: qty, price, total }];
        const now = new Date(), year = now.getFullYear(), date = now.toISOString();
        const expiredDate = new Date(Date.now() + crypto.randomInt(14, 61) * 86400000).toISOString();

        const clientId = idOf(await api('POST', '/client/create', {
          name: `${company} (${first} ${last})`, email: `${EMAIL_PREFIX}${runId}-${n}@runshore.test`,
          phone: `+447700900${String(crypto.randomInt(0, 1000)).padStart(3, '0')}`, country: 'GB',   // IDURAR stores the country code (label: United Kingdom)
          address: `${crypto.randomInt(1, 200)} High Street, ${pick(CITIES)}`, createdBy: String(admin._id) }), 'customer'); c.customers++;
        const quoteId = idOf(await api('POST', '/quote/create', {
          number: next.quote++, year, date, expiredDate, client: clientId, items: structuredClone(items),
          taxRate: 0, discount: 0, status: ['draft', 'pending', 'sent'][n % 3], notes: tag, content: `Quotation for ${company}` }), 'quote'); c.quotes++;
        recentQuotes.push({ id: quoteId, items }); if (recentQuotes.length > 10) recentQuotes.shift();
        const invoiceId = idOf(await api('POST', '/invoice/create', {
          number: next.invoice++, year, status: ['draft', 'pending', 'sent'][(n + 1) % 3], date, expiredDate,
          client: clientId, items: structuredClone(items), taxRate: 0, notes: tag }), 'invoice'); c.invoices++;
        if (n % 3 !== 2) {   // 0 -> paid in full, 1 -> part paid, 2 -> left unpaid
          const amount = n % 3 === 0 ? total : Math.max(1, Math.floor(total * 0.4));
          await api('POST', '/payment/create', { number: next.payment++, client: clientId, invoice: invoiceId, date, amount,
            ref: tag, description: `RunShore workload payment ${tag}` }); c.payments++;
        }

        // ---- writes: every 3rd cycle a recent quote is accepted or declined
        if (n % 3 === 0 && recentQuotes.length > 1) {
          const q = recentQuotes[crypto.randomInt(0, recentQuotes.length - 1)];
          await api('PATCH', `/quote/update/${q.id}`, { items: structuredClone(q.items), taxRate: 0, discount: 0,
            status: pick(['accepted', 'accepted', 'declined']) }); c.updates++;
        }

        // ---- writes: keep the newest KEEP bundles; delete older ones through the API (dependants first)
        const old = await M.Invoice.find({ ...F.invoices, removed: false }).sort({ created: -1 }).skip(KEEP).select('_id client').lean();
        for (const inv of old) {
          for (const p of await M.Payment.find({ invoice: inv._id, removed: false }).select('_id').lean()) { await api('DELETE', `/payment/delete/${p._id}`); c.deletes++; }
          await api('DELETE', `/invoice/delete/${inv._id}`); c.deletes++;
          for (const q of await M.Quote.find({ ...F.quotes, client: inv.client, removed: false }).select('_id').lean()) { await api('DELETE', `/quote/delete/${q._id}`); c.deletes++; }
          if (await M.Client.exists({ _id: inv.client, ...F.clients, removed: false })) { await api('DELETE', `/client/delete/${inv.client}`); c.deletes++; }
        }
        if (n % PURGE_EVERY === 0) c.purged += await purgeRemoved();

        // ---- reads: what the dashboard and a user's browsing do
        for (const ep of ['/invoice/summary', '/quote/summary', '/payment/summary', '/client/summary',
          '/invoice/list?page=1&items=10', `/client/read/${clientId}`]) { await api('GET', ep); c.reads_ok++; }
      } catch (e) {
        cycleErr++; say('ERROR ' + e.message.replace(/\/\/[^@]*@/, '//****@'));
        if (/ECONNREFUSED|server selection|MongoNetwork|MongoServerSelection|connection .* closed/i.test(e.message)) {
          stopReason = 'MongoDB or backend connection lost (is the port-forward / IDURAR backend up?)';
        }
      }
      c.errors += cycleErr;
      badInRow = cycleErr ? badInRow + 1 : 0;
      if (badInRow >= MAX_ERRS) { stopReason = `${MAX_ERRS} failing cycles in a row (is IDURAR / the MongoDB port-forward up?)`; break; }
      if (stopReason) break;
      if (n === 1 || n % 10 === 0) {
        const rate = (n / Math.max(1, (Date.now() - t0) / 1000)).toFixed(2);
        say(`PROGRESS cycle=${n} reads_ok=${c.reads_ok} customers+=${c.customers} quotes+=${c.quotes} invoices+=${c.invoices}`
          + ` payments+=${c.payments} updates=${c.updates} deletes=${c.deletes} errors=${c.errors} cycles/s=${rate}`
          + ` left=${Math.max(0, Math.round((end - Date.now()) / 1000))}s`);
      }
      if (pause) await sleep(pause);
    }
  } finally {
    await logout();
    try { c.purged += await purgeRemoved(); } catch (_) { /* database may be gone */ }
    let now = 'unknown'; try { now = await liveCustomers(); } catch (_) { /* database may be gone */ }
    const secs = Math.round((Date.now() - t0) / 1000);
    say(`DONE reason="${stopReason || 'exited unexpectedly'}" seconds=${secs} cycles=${c.cycles} reads_ok=${c.reads_ok}`
      + ` customers=${c.customers} quotes=${c.quotes} invoices=${c.invoices} payments=${c.payments} updates=${c.updates}`
      + ` deletes=${c.deletes} purged=${c.purged} errors=${c.errors} workload_customers_now=${now} session=closed`);
    try { await mongoose.disconnect(); } catch (_) { /* ignore */ }
  }
  process.exit(c.errors > 0 && c.customers === 0 ? 1 : 0);
}

main().catch(async (e) => { say('STOP ' + String(e && e.message || e).replace(/\/\/[^@]*@/, '//****@')); process.exit(1); });
