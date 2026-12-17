# Anakonda Service Mesh

Anakonda is a lightweight service mesh for serverless platforms such as Knative. Instead of running a long-lived sidecar
proxy next to every function instance, it processes each request in a short-lived sidecar that runs in its own
lightweight sandbox. A trusted runtime on each node handles I/O, shared state, and the order in which policies run.

Anakonda currently supports the following policies:

- authorization
- JWT authentication
- mutual TLS
- rate limiting
- circuit breaking
- retries
- telemetry (through Zipkin)

It is built on top of [Dandelion](https://github.com/eth-easl/dandelion), a system for running serverless workloads as
pure compute functions.

## Directory structure

```
├── server/                     # per-node runtime: proxy, policies, and configuration
├── dispatcher/                 # schedules sidecars and policies for execution
├── machine_interface/          # sandbox backends (e.g., KVM and process-based)
├── dparser/                    # parser for Dandelion's composition language
├── dandelion_commons/          # types shared by the other modules
├── anakonda_iptables_manager/  # per-node daemon that blocks traffic bypassing Anakonda
├── config/                     # example configuration
└── artifact_evaluation/        # scripts and instructions for reproducing NSDI'27 paper results
```

## Getting started

Anakonda is written in Rust and needs access to `/dev/kvm` when using the KVM backend. To build the per-node runtime,
run:

```bash
cargo build --release --bin dandelion_server -F kvm,unpin_proxy,reqwest_io
```

To see all configuration options, run `./target/release/dandelion_server --help`.

To deploy Anakonda on a Knative cluster and reproduce our experiments, follow
the [artifact evaluation instructions](artifact_evaluation/README.md).

## License

Anakonda is available under the [MIT license](LICENSE).
