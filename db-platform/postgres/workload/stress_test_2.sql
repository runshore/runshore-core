-- Simulated heavy analytical query patterns to trigger slow execution monitoring
SELECT 
    b.bid,
    count(a.aid) as total_active_accounts,
    sum(a.abalance) as aggregated_branch_balance,
    avg(a.abalance) as average_account_weight
FROM pgbench_branches b
JOIN pgbench_accounts a ON a.bid = b.bid
WHERE a.abalance != 0
GROUP BY b.bid
ORDER BY aggregated_branch_balance DESC;

-- Force a sequential scan across a subset of random transactions
SELECT * FROM pgbench_history 
WHERE delta > 0 
ORDER BY mtime DESC 
LIMIT 100;

