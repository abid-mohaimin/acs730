# Final Practice -- Notes

## Task 5: the monitoring signal

My alarm watches the Deployment's available replicas against its desired count (available below 2 for more than two minutes), and on the broken Task 2 Deployment it would have shown 0 of 2 pods available, with the readiness probe failing on port 8080 while the app listened on 8000, so the problem would have been visible right after the rollout instead of being found later through a failed curl.
