# Exercise 41 — Kubernetes supply-chain security with cosign, SBOMs and Kyverno

Exercise 12 taught you to scan images in CI. Scanning finds known
vulnerabilities, but it answers a different question from the one
that matters at deploy time: **is this the image we built, or has
somebody swapped it?** A scan cannot tell you that. A signature
can.

This exercise closes that gap. You sign the demo image with
[cosign](https://github.com/sigstore/cosign), generate an SBOM
(software bill of materials) with [syft](https://github.com/anchore/syft)
so the image carries its own ingredient list, and install
[Kyverno](https://kyverno.io/) as an admission controller that
refuses to run any image without a valid signature. Then you prove
the control works by trying to deploy an unsigned copy of the same
app and watching it get rejected.

Everything runs locally: a registry container, a kind cluster, and
real signatures. No cloud account, no Rekor transparency log, no
keyless ceremony — the lab uses a plain cosign keypair so you can
see every step. The notes at the end explain what changes in
production.

## What you will learn

- Why image scanning and image signing solve different problems,
  and why a cluster that only scans still runs whatever it is told
  to run.
- How cosign signing works: a keypair, a signature stored in the
  registry next to the image, and verification against the public
  key at deploy time.
- What an SBOM is and why you want one: a machine-readable list of
  every package inside the image, attached to the image itself so
  an audit does not depend on rebuilding it.
- How admission control enforces policy: Kyverno's `verifyImages`
  rule checks the signature before any pod is created, so an
  unsigned image never runs — it is not detected later, it is
  refused up front.
- Where the trust actually lives: the private key. Whoever holds
  it can sign anything and pass your policy, which is why key
  handling is the whole game (see Notes).

## Prerequisites

- `docker`, `kind`, `kubectl`, `helm`
- `cosign` and `syft` — download the binaries from their GitHub
  releases pages (linked above) and put them on your `PATH`
- A machine that can run kind (the scripts do not need a cloud
  account)

## Steps

### 1. Create the cluster, registry and Kyverno

```bash
./scripts/setup.sh
```

This starts a local registry on `localhost:5001`, creates a kind
cluster called `lab-supply-chain` wired to pull from it, installs
Kyverno via Helm, and pushes the demo image under two tags:

| Tag | What it is |
| --- | --- |
| `localhost:5001/demo-app:v1` | The image you will sign |
| `localhost:5001/demo-app:unsigned` | The same image, deliberately never signed |

Nothing is signed yet and no policy is applied at this point —
the policy needs the cosign public key, which does not exist
until the next step.

### 2. Sign the image and turn the policy on

```bash
./scripts/sign.sh
```

This generates a cosign keypair in `keys/` (set `COSIGN_PASSWORD`
first if you want a passphrase; the default is empty, which is
fine for a lab and wrong for anything real), signs `:v1`,
generates an SBOM with syft and attaches it to the image, then
renders the Kyverno policy with your real public key and applies
it together with the signed Deployment:

| File | What it does |
| --- | --- |
| `manifests/02-kyverno-verify-image.yaml` | Policy template — apply the rendered copy, not this file |
| `generated/verify-image-policy.yaml` | The same policy with your public key filled in |
| `manifests/01-deployment-signed.yaml` | The signed app, 2 replicas |

The policy is `validationFailureAction: Enforce` and matches pods
in the `supply-chain-demo` namespace whose images come from
`localhost:5001/*`. Kyverno checks the signature at admission
time; `background: false` means it never scans existing resources,
it only gates new ones.

### 3. Prove the unsigned image is blocked

```bash
./scripts/verify.sh
```

It verifies `:v1` (passes), verifies `:unsigned` (fails — no
signature exists), tries to apply `manifests/03-deployment-unsigned.yaml`
(Kyverno rejects it at admission, so no pod is ever created),
curls the signed app, and downloads the SBOM back out of the
registry to show it is really attached to the image.

### 4. Run the checks

```bash
./scripts/test.sh
```

It verifies Kyverno is running, the policy is `Enforce` and covers
`localhost:5001/*`, the signed Deployment is available, the
unsigned Deployment was never created, the signature verifies,
the SBOM lists packages, and the private key is not tracked in
git.

## Tasks

1. **Tamper with the image.** Rebuild the demo image with a
   different `APP_VERSION`, push it as `:v1`, and do not re-sign
   it. What happens when you try to restart the Deployment?
   What does `cosign verify` say, and why is that the correct
   answer even though the image is "yours"?
2. **Read the SBOM.** Open `sbom.spdx.json` and find the Python
   version and the Flask version. Now rebuild the app with a
   newer Flask, re-sign, and regenerate the SBOM. Which step
   would a vulnerability scanner in CI (exercise 12) have caught
   that this lab would not, and vice versa?
3. **Audit the trust boundary.** The policy trusts any image
   signed with the key in `keys/`. List every person or system
   that could sign an image that passes the policy in this lab.
   Now list who could do it if the key lived in a cloud KMS and
   only the CI pipeline had permission to use it. What changed?
4. **Keyless signing.** Read the cosign docs on keyless signing
   with Fulcio and Rekor. What replaces the private key file, and
   what does the transparency log give you that a local keypair
   cannot? When would you still choose a keypair?
5. **Write the policy for a real team.** Your policy currently
   covers `localhost:5001/*` in one namespace. Draft the
   ClusterPolicy you would use for a production cluster with a
   private registry and three namespaces — which images must be
   signed, which (if any) are exempt, and how you would handle
   third-party images like `nginx` or `postgres` that you did
   not build yourself.

## Cleanup

```bash
kind delete cluster --name lab-supply-chain
docker rm -f kind-registry
rm -rf keys generated sbom.spdx.json
```

## Notes

- Scanning finds known bad ingredients; signing proves the image
  is the one you built. You need both — a signed image can still
  contain a vulnerable package, and a scanned image can still be
  swapped after the scan.
- The signature lives in the registry next to the image, as an
  OCI artifact. Anyone with registry access can see it; only
  the key holder can make a valid one. That is why the private
  key is the trust boundary, not the registry.
- **Never commit `keys/cosign.key`.** It is not in this exercise's
  file list on purpose. Anyone with it can sign any image and
  pass your policy. In production, keep the key in a KMS (AWS
  KMS, GCP KMS, Vault) so it can be used but never copied, or
  use keyless signing so there is no private key file at all.
- `background: false` is deliberate: this policy gates admission
  only. A `background: true` policy would also report on existing
  resources, which is useful for auditing a cluster you inherit
  but noisy while you are learning.
- Kyverno's `verifyImages` is one way to enforce signatures.
  Kubernetes 1.30+ ValidatingAdmissionPolicy cannot verify
  signatures on its own — it needs an external webhook or a
  policy engine like Kyverno. If your cluster already runs
  OPA/Gatekeeper, the same idea applies with a different policy
  language.
- The SBOM is attached with `cosign attach sbom`, which stores it
  as an OCI referrer. `cosign download sbom` fetches it back, and
  scanners like Grype can read it directly from the registry
  without pulling the image.
