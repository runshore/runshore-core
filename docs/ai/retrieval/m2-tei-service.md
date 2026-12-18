# RAG M2 embedding service (step 2.4)

Governing doc: ADR-003. Manifest: `platform/ai/embeddings/kubernetes/tei-embeddings.yaml`.
Client: `ui/backend/ai/embed_tei.go` (tests: `embed_tei_test.go`, fake TEI server, no network).
The client is used by the index builder and by Ask AI query-time vector/hybrid retrieval. M2.5 measured the service memory on Lima and the laptop; M3 connects it to the live retrieval path.

## Service
| Item | Value |
|---|---|
| Server | Hugging Face Text Embeddings Inference, image `ghcr.io/huggingface/text-embeddings-inference:cpu-1.9.4` (Apache-2.0) |
| Model | `BAAI/bge-small-en-v1.5` (MIT, 384 dimensions), revision `5c38ec7c405ec4b44b94cc5a9bb96e735b38267a` |
| Where | K3s, namespace `runshore-ai`, Deployment and Service `tei-embeddings` (port 80 to container 8080) |
| Start | `replicas: 0`: starts on first use; lexical search stays the fallback |
| Resources | CPU 250m request / 2 limit; memory 512Mi request / 768Mi limit (to be confirmed by step 2.5) |
| Model cache | PVC `tei-model-cache` (1Gi) at `/data`: a restart does not download the model again |
| Probes | startup (up to 5 minutes for the first download), readiness and liveness on `/health` |
| Hardening | no service-account token, no privilege escalation, all capabilities dropped, RuntimeDefault seccomp |

Pinned on purpose: another image or model revision can give different vectors. The index records the
model as `BAAI/bge-small-en-v1.5@<revision>`, so a new revision re-embeds every chunk once.

## Client
- `connectTEIEmbedder` calls `GET /info` and refuses a server that serves another model.
- `Embed` calls `POST /embed` with `normalize` and `truncate` on, in batches of at most 32 (or the
  server's `max_client_batch_size` if smaller), and checks one vector per text, 384 values, no NaN/Inf.
- Standard library only; every request has a timeout and a capped reply size; the URL may not carry
  credentials. Query-time configuration: `RAG_QUERY_EMBED_URL`, then `RAG_EMBED_URL`, then
  `http://127.0.0.1:18080`. If TEI is unavailable, Ask AI reports lexical fallback.

## Building the index with the real model (step 2.5 does this)
```
kubectl --context k3s apply -f platform/ai/embeddings/kubernetes/tei-embeddings.yaml
kubectl --context k3s -n runshore-ai scale deployment/tei-embeddings --replicas=1
kubectl --context k3s -n runshore-ai rollout status deployment/tei-embeddings --timeout=5m
kubectl --context k3s -n runshore-ai port-forward svc/tei-embeddings 18080:80
RAG_EMBED_URL=http://127.0.0.1:18080 bash tools/rag-index-build.sh
```
Without `RAG_EMBED_URL` the builder keeps the offline fake embedder (`fake-sha256-384`).
