# Final Practice -- Notes

## Task 5: the monitoring signal

My alarm watches StatusCheckFailed on the self-hosted runner that hosts the kind cluster, and if it had existed before Task 2 it would have stayed in OK the whole time, because the EC2 host was healthy while the Deployment was rejected for its label mismatch and then had Pods failing readiness on the wrong port, which shows that host health is not the same as application health and that a replicas-unavailable or /healthz signal is what would actually have caught that failure. I set the threshold to a Maximum of at least 1 for 2 of 2 one-minute periods because the metric is published every minute and is only ever 0 or 1, so any 1 is a real failure, but requiring two in a row stops one flaky check from sending an alert, and I treat missing data as breaching because no data means the instance, and the cluster on it, is down.
