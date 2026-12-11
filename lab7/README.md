# Lab 7: Kubernetes on kind, with CI/CD

This folder holds my Lab 7 work. Week 9 runs my Lab 4 Flask image on a kind cluster on my EC2 workstation, using five manifests in their own `lab7` namespace. Week 10 adds a self-hosted runner and a deploy workflow that checks its own rollout.

## Week 9

### 1. Pinned tool versions

I used kubectl v1.31.1, kind v0.24.0 and kubeconform v0.8.0, all installed by `./scripts/install-lab-tools.sh lab7`. kind 0.24.0 created the node from `kindest/node:v1.31.0`, so the client and the cluster are on the same minor version. I pinned them because an unpinned kubectl can drift away from the node image and start giving version skew warnings, or calling APIs the cluster does not have. The same goes for kubeconform: my CI workflow installs v0.8.0, the same version I run on the workstation, so local and CI agree on what `-strict` means. With pinned versions, "it worked for me" actually means something to someone else.

### 2. Why kind on EC2 and not EKS

This was a cost decision, not a permissions problem. `eks:CreateCluster` is permitted in our Learner Lab account, so I could have built an EKS cluster. The problem is that the EKS control plane bills $0.10 per cluster per hour in standard support, whether anything is deployed or not. That is about $73 per month (730 hours), and it goes up to $0.60 per hour if the Kubernetes version slips into extended support. Our whole term budget is $50, so an EKS control plane on its own would use it up in about 500 hours, roughly 21 days, before paying for a single worker node. kind adds nothing on top of the machine I already pay for, because the cluster is just Docker containers on my workstation. The real cost of this lab is resizing the workstation to t3.large, which is about $0.0832 per hour (around $2 per day), and only while it is running. I stop it when I am not working and size it back to t3.micro at the end.

### 3. What a label selector does

A label selector is how Kubernetes objects find each other, because nothing is linked by name or ID. The Deployment's `selector.matchLabels` (`app: acs730-lab4`) is how it recognises its own pods, and the Service has its own separate selector that decides which pod IPs go into its Endpoints. Neither one is inherited from the other. If the Service selector is wrong, nothing complains: the pods stay Running, but `kubectl get endpoints` shows `<none>` and curl fails. For the Deployment, the handout says a selector that does not match the pod template keeps creating pods forever, but when I tested it with a server-side dry run the API server simply rejected it:

```
The Deployment "acs730-lab4" is invalid: spec.template.metadata.labels: Invalid value: map[string]string{"app":"wrong-label"}: `selector` does not match template `labels`
```

So in apps/v1 the Deployment mismatch is caught up front, and the Service mismatch is the one that fails silently.

### Recreating everything

`lab7/scripts/create-cluster.sh` rebuilds the whole thing from nothing. It deletes any old `acs730` cluster, creates a new one from `kind-cluster.yaml` (which maps NodePort 30080 to 127.0.0.1 on the workstation), builds and loads the image, applies `namespace.yaml` on its own, then applies the rest of `k8s/` and waits for the rollout. The namespace goes first by itself because kubectl applies a folder in filename order, so `configmap.yaml` would be sent before `namespace.yaml` and fail with `namespaces "lab7" not found`. Since the cluster lives in Docker, any stop/start or lab reset destroys it, so this script is my recovery plan.

### Image tag and kind load

The image is tagged `v1` and not `latest` because `latest` is not a version: you cannot tell which code is running, and a rollback has nothing to go back to. It would also flip the default pull policy to Always. Before I ran `kind load`, both pods sat in ErrImagePull and then ImagePullBackOff. The kubelet expanded the name to `docker.io/library/acs730-lab4:v1` and tried Docker Hub, which answered "pull access denied, repository does not exist". The image only existed in my workstation's Docker, and the kind node has its own containerd image store. `kind load docker-image acs730-lab4:v1 --name acs730` copied it into the node, and the same two pods recovered on their own without a re-apply.

### Why NodePort

The Service is NodePort on 30080, which is the port `kind-cluster.yaml` maps through to the workstation. A LoadBalancer Service needs a cloud controller to hand out an address, and kind does not have one, so it just stays pending (Experiment 2 below shows this).

### Scaling

`week09-scaling.txt` shows the Deployment at 2/2 before and 4/4 after. The two original pods (`7sqn4` and `n8w9f`) kept running at 4m33s old while the two new ones were 6s old, so scaling up adds pods and does not restart the ones already serving. When I deleted all four pods, four new ones appeared within 5 seconds because the declared state still said 4. They were all at 0/1 for a few seconds while the readiness probe ran, so deleting every pod at once does cause a short outage. The only way to actually get back to 2 was to change the declaration with `kubectl scale --replicas=2`.

## Experiments

### Experiment 4: Change a ConfigMap and watch nothing happen

Prediction: I expected the pods to keep the old LOG_LEVEL after `kubectl apply`, because environment variables are set when a container starts, but I was not fully sure whether Kubernetes would restart them for me.

What happened: after changing LOG_LEVEL to `debug` and applying, the ConfigMap said `debug` but `printenv` inside a running pod still said `info`. Nothing restarted and no warning appeared. After `kubectl rollout restart`, the new pods printed `debug`. Values from `envFrom` are copied into the container only when it starts, so a deploy that only changes a ConfigMap reports success while the running app keeps the old setting. I set it back to `info` and restarted again.

### Experiment 2: Ask kind for a load balancer

Prediction: I expected EXTERNAL-IP to stay `<pending>`, and I guessed there would at least be a warning event explaining why.

What happened: I watched it for two minutes and EXTERNAL-IP stayed `<pending>` the whole time. `kubectl describe svc` showed `Events: <none>` and there were no events in the namespace at all, so my guess about a warning was wrong. The missing piece is a cloud controller, the component that sees a LoadBalancer Service and asks the cloud provider for a real load balancer. kind has none, so nothing ever answers. On EKS, the AWS integration would have created an Elastic Load Balancer and filled in its DNS name. The app still answered on port 30080 the whole time, because a LoadBalancer Service is built on top of a NodePort. I switched it back to NodePort afterwards.
