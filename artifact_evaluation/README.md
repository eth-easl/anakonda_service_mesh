# Instructions for NSDI'27 artifact evaluation

This guide shows how to reproduce Figures 2, 5, and 6.

Unless stated otherwise:
- run commands starting with `scripts/` on your local machine, from the `artifact_evaluation` folder of this repository. Your local machine needs SSH access to all nodes.
- run `kubectl` and `go` commands, and edit files in `cmd/` and `workloads/`, on `node0` in `~/invitro-loader`.

Run sections II to VI in order, since each one builds on the settings of the previous ones. To repeat an earlier section, first undo the changes made in the later ones.

## I Cluster setup

1. Create a Cloudlab cluster that has 14 `xl170` machines (`node0` to `node13`). `node0` is the control plane, `node1` is reserved for monitoring, and the rest are worker nodes. Always pass the nodes to the scripts in this order, since they rely on it. For profile use `https://www.cloudlab.us/p/faas-sched/dirigent`. You will need around 5 hours for the experiments. We recommend reserving the machines in advance on CloudLab.
2. Configure `scripts/config.json`, which the plotting scripts use later. Set `cp_node` to the name of `node0`, and `excluded_nodes` to the names of `node0` and `node1`. Use the first part of the hostname you pass to the scripts, e.g., `hp044` for `user@hp044.utah.cloudlab.us`.
3. On your local machine, clone `https://github.com/eth-easl/invitro-loader.git` and, from inside that clone, run `./scripts/setup/create_multinode.sh user@node0.cloudlab.us user@node1.cloudlab.us ... user@node13.cloudlab.us`. This will set up a Knative/Kubernetes/Istio cluster with these machines and it may take up to 30 minutes to complete. The cluster can be reused.
4. Log into `node0` and do `git clone https://github.com/eth-easl/invitro-loader.git`
5. Check that the cluster works by running `go run cmd/loader.go --config cmd/config_knative_rps.json --verbosity trace`. This takes about 2 minutes and sends one request per second to a test function. If everything works, the log shows a `(Replied)` line for each `(Invoke)` line.
6. Copy the trace from `azure_200` to `node0:~/invitro-loader/data/traces/azure_200`
7. Configure `TracePath` to `data/traces/azure_200` in `~/invitro-loader/cmd/config_knative_trace.json`.
8. On your local machine, run `scripts/generate_certificates.sh`. This will generate the certificates and keys for the mutual TLS policy into `scripts/anakonda_policies/mtls_certificates`.

## II Baseline (Knative - no service mesh)

**Before each 30-minute experiment (II to VI), we recommend repeating the 2-minute check from I.5** to catch configuration problems early. Run it right before starting the experiment, after all other steps in that section. First, set `ServiceMesh`, `InvokeProtocol`, `EndpointPort`, and `RootCAPath` in `cmd/config_knative_rps.json` to the same values as in `cmd/config_knative_trace.json`.

1. On your local machine, run `scripts/start_resource_monitoring.sh user@node0.cloudlab.us user@node1.cloudlab.us ... user@node13.cloudlab.us`.
2. On `node0`, start `tmux` and run `go run cmd/loader.go --config cmd/config_knative_trace.json` from `~/invitro-loader`.
3. Wait for the experiment to complete, then gather the results on your local machine:
   - Copy the loader output by running `scp user@node0.cloudlab.us:~/invitro-loader/data/out/experiment_duration_30.csv .`
   - Run `scripts/collect_resource_monitoring.sh user@node0.cloudlab.us user@node1.cloudlab.us ... user@node13.cloudlab.us`. This stops the monitoring and saves one `utilization_*.csv` file per node into the current folder.
   - Put all these files into one folder, and use a separate folder for each experiment. Collect the results before starting the next experiment, since each run overwrites the previous results.

## III Baseline (Knative - Istio, sidecar with no policies)

1. Run `kubectl label namespace default istio-injection=enabled`.
2. Before starting the 30-minute experiment, we recommend running the 2-minute check from I.5 to make sure that Istio sidecars are injected. While the check is running, run `kubectl get pods` in another terminal. Each function pod should have 3/3 ready containers: the function, the Knative queue-proxy, and the Istio sidecar. If it shows 2/2, the sidecar is missing.
3. Do the same as in II.

## IV Baseline (Knative - Istio, sidecar with policies)

1. Edit `cmd/config_knative_trace.json` and set `ServiceMesh` to `Istio`.
2. Run `kubectl label namespace knative-serving istio-injection=enabled`. Then inject sidecar into knative Activator by editing the `spec.template.metadata.annotations`, by adding `sidecar.istio.io/inject: "true"`. The command is `kubectl edit deployment activator -n knative-serving`. To verify that the sidecar has been injected, run `kubectl get pods -n knative-serving` and check that the `activator` pod has 2/2 ready containers.
3. Install Zipkin, which the Istio telemetry policy sends traces to, by running `kubectl apply -f https://raw.githubusercontent.com/istio/istio/release-1.20/samples/addons/extras/zipkin.yaml`.
4. Do the same as in II. If you run the 2-minute check first, run the cleanup script from the next step before starting the 30-minute experiment, so that the policies of the test function do not carry over.
5. Run the service mesh policy cleanup script `pushd ~/invitro-loader/pkg/driver/istio_policies && ./cleanup.sh && popd`.
6. Remove Zipkin by running `kubectl delete -f https://raw.githubusercontent.com/istio/istio/release-1.20/samples/addons/extras/zipkin.yaml`.

## V Anakonda (Knative - Anakonda, sidecars with no policies)

1. Run `kubectl label namespace knative-serving istio-injection-`, remove the annotation set in IV.2, and run `kubectl rollout restart deployment activator -n knative-serving`. Check that the `activator` pod has 1/1 ready containers.
2. On your local machine, clone Anakonda by running `git clone --branch=dev/sidecar https://github.com/eth-easl/anakonda_service_mesh.git $HOME/projects/anakonda`. The deployment script uses this clone to pick the branch to install on the nodes. If you clone it elsewhere, update `DANDELION_DIR` in `scripts/setup.cfg`.
3. In `scripts/setup.cfg`, make sure that `AUTHORIZATION_POLICY`, `CIRCUIT_BREAKING`, `JWT_POLICY`, `MUTUAL_TLS`, `RATE_LIMITING`, `RETRY_POLICY`, and `TELEMETRY` are all set to `0`.
4. Run `scripts/remote_knative_anakonda.sh user@node0.cloudlab.us user@node1.cloudlab.us ... user@node13.cloudlab.us`. This will set up Anakonda on top of Kubernetes and Knative. Wait for it to compile and complete. "Not found" errors are expected on the first run, since the script first removes previous deployments. To check that Anakonda is running, run `ssh user@node2.cloudlab.us "pgrep -af '[r]elease/dandelion_server'"` for each worker node (`node2` to `node13`); it should print the running process. If it prints nothing, look for errors in the `dandelion` tmux session on that node.
5. Edit `cmd/config_knative_trace.json` and set `ServiceMesh` to `""`.
6. In `~/invitro-loader/workloads/container/trace_func_go.yaml` set `spec.template.metadata.annotations` for `sidecar.istio.io/inject` to `false`.
7. Before starting the 30-minute experiment, we recommend running the 2-minute check from I.5 to make sure that Istio sidecars are no longer injected. While the check is running, run `kubectl get pods` in another terminal. Each function pod should have 2/2 ready containers: the function and the Knative queue-proxy. If it shows 3/3, check the previous step.
8. Do the same as in II.

## VI Anakonda (Knative - Anakonda, sidecars with policies)

1. In `scripts/setup.cfg`, set `AUTHORIZATION_POLICY`, `CIRCUIT_BREAKING`, `JWT_POLICY`, `MUTUAL_TLS`, `RATE_LIMITING`, `RETRY_POLICY`, and `TELEMETRY` to `1`.
2. Run `scripts/remote_knative_anakonda.sh user@node0.cloudlab.us user@node1.cloudlab.us ... user@node13.cloudlab.us`. This will set up Anakonda with policies enabled. Wait for it to complete, and check that Anakonda is running as in V.4.
3. On your local machine, run `scripts/create_combined_pem.sh user@node0.cloudlab.us`. This will create `combined.pem` from the generated certificates and copy it to `~/invitro-loader/combined.pem` on `node0`. Rerun this and the previous step if you regenerate the certificates.
4. In `~/invitro-loader/cmd/config_knative_trace.json`, set `InvokeProtocol` to `https`, `EndpointPort` to `443`, and `RootCAPath` to `~/invitro-loader/combined.pem` (make sure to resolve the `~`).
5. Do the same as in II.

## VII Plotting results

The plotting scripts need Python 3.9 or newer and can run on your local machine. Install their dependencies with `pip3 install pandas numpy scipy "matplotlib>=3.6"`.

1. Put the results of each experiment into the matching folder in `scripts/`. Create the folders if they don't exist: `knative_no_istio` (II), `knative_sidecar_no_policy` (III), `knative_sidecar_policy` (IV), `knative_anakonda_no_policy` (V), and `knative_anakonda_policy` (VI).
2. Run `python3 scripts/slowdown.py`. This creates `scripts/per_invocation_slowdown.png`, which corresponds to Figure 5. Figure 2 shows the first three curves of the same plot (II, III, and IV).
3. Run `python3 scripts/aggregated_utilization_combined.py`. This creates `scripts/aggregated_resources.png`, which corresponds to Figure 6.
4. Compare results to what was reported in the paper.
