# Final Practice -- Notes

## Task 5: the monitoring signal

My alarm watches StatusCheckFailed on the runner instance that hosts the kind cluster, and during the broken Task 2 deployment it would have stayed OK the whole time, because the EC2 host itself was healthy even though the Deployment was rejected and the Pods were failing readiness, which showed me that host health is not the same as application health. I alarm when the check fails for 2 one-minute periods in a row because EC2 publishes this metric every minute as a 0 or 1, so two failures in a row means a real problem and not a one-off glitch, and I treat missing data as breaching because if the instance stops sending data, the cluster running on it is down too.
