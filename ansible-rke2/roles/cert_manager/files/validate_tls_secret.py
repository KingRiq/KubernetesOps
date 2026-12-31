"""Select a wildcard Secret for recovery without writing private keys to disk."""
import base64
import datetime as dt
import json
import pathlib
import re
import subprocess
import sys
import tempfile

NAME = "galaxia-tls"
NAMESPACE = "istio-ingress"
NAMES = {"*.moonlightgrove.love", "moonlightgrove.love"}
ISSUER = {
    "cert-manager.io/issuer-name": "letsencrypt-prod",
    "cert-manager.io/issuer-kind": "ClusterIssuer",
    "cert-manager.io/issuer-group": "cert-manager.io",
    "cert-manager.io/certificate-name": "galaxia-god-cert",
}


class Invalid(Exception):
    pass


def openssl(args, data=None):
    result = subprocess.run(
        ["openssl", *args], input=data, capture_output=True, check=False,
        timeout=30,
    )
    if result.returncode:
        raise Invalid("OpenSSL validation failed")
    return result.stdout


def decode(data, key):
    try:
        return base64.b64decode(data[key], validate=True)
    except (KeyError, TypeError, ValueError):
        raise Invalid("missing or malformed TLS data") from None


def verify(secret, legacy=False):
    if not isinstance(secret, dict):
        raise Invalid("invalid Secret document")
    meta = secret.get("metadata") or {}
    data = secret.get("data") or {}
    if secret.get("type") != "kubernetes.io/tls" or (
        meta.get("name"), meta.get("namespace")
    ) != (NAME, NAMESPACE):
        raise Invalid("unexpected Secret identity or type")
    cert = decode(data, "tls.crt")
    key = decode(data, "tls.key")
    info = openssl(["x509", "-noout", "-dates", "-subject", "-issuer",
                    "-nameopt", "RFC2253", "-ext", "subjectAltName"], cert).decode()
    dates = dict(re.findall(r"^(notBefore|notAfter)=(.+)$", info, re.M))
    try:
        start, end = [
            dt.datetime.strptime(dates[field], "%b %d %H:%M:%S %Y %Z")
            .replace(tzinfo=dt.timezone.utc)
            for field in ("notBefore", "notAfter")
        ]
    except (KeyError, ValueError):
        raise Invalid("unreadable validity dates") from None
    now = dt.datetime.now(dt.timezone.utc)
    if not start <= now < end:
        raise Invalid("certificate is expired or not yet valid")
    if set(re.findall(r"DNS:([^,\s]+)", info)) != NAMES:
        raise Invalid("certificate DNS SANs do not match")
    cert_pub = openssl(["x509", "-pubkey", "-noout"], cert)
    cert_pub = openssl(["pkey", "-pubin", "-outform", "DER"], cert_pub)
    key_pub = openssl(["pkey", "-passin", "pass:", "-pubout", "-outform", "DER"], key)
    if cert_pub != key_pub:
        raise Invalid("certificate and private key do not match")
    # Validate the publicly trusted chain; only the public certificate is
    # written to a temporary file. The private key stays in memory.
    issuer = next((line for line in info.splitlines() if line.startswith("issuer=")), "")
    if not re.search(r"(?:^issuer=|,)O=Let's Encrypt(?:,|$)", issuer):
        raise Invalid("certificate issuer is not Let's Encrypt")
    with tempfile.TemporaryDirectory() as directory:
        pem = pathlib.Path(directory) / "chain.pem"
        pem.write_bytes(cert)
        openssl(["verify", "-purpose", "sslserver", "-untrusted", str(pem), str(pem)])
    annotations = dict(meta.get("annotations") or {})
    if not legacy and any(annotations.get(k) != v for k, v in ISSUER.items()
                          if k != "cert-manager.io/certificate-name"):
        raise Invalid("issuer metadata is absent or inconsistent")
    # Legacy PEM exports have no annotations. Only reconstruct them after
    # verifying the trusted Let's Encrypt chain, exact SANs and key pair.
    annotations.update(ISSUER)
    annotations.pop("kubectl.kubernetes.io/last-applied-configuration", None)
    result = {
        "apiVersion": "v1",
        "kind": "Secret",
        "type": "kubernetes.io/tls",
        "metadata": {"name": NAME, "namespace": NAMESPACE,
                     "annotations": annotations, "labels": meta.get("labels") or {}},
        "data": data,
    }
    # cert-manager normally renews after two-thirds of the actual lifetime.
    renewal_due = now >= end - (end - start) / 3
    return result, renewal_due


def output(action, reason, secret=None):
    value = {"action": action, "reason": reason}
    if secret is not None:
        value["secret"] = secret
    print(json.dumps(value))


def renewal_note(due):
    return " Normal certificate renewal may be due." if due else ""


def main():
    config = json.load(sys.stdin)
    if config["existing"] is not None:
        try:
            _, due = verify(config["existing"])
            output("keep", "Existing wildcard Secret is valid; leaving it untouched."
                   + renewal_note(due))
        except Invalid as exc:
            output("keep", "Existing wildcard Secret is not a verified recovery candidate ("
                   + str(exc) + "); leaving it untouched for cert-manager reconciliation.")
        return

    failures = []
    try:
        with open(config["snapshot_path"], encoding="utf-8") as handle:
            snapshot = json.load(handle)
        restored, due = verify(snapshot)
        output("restore", "Restoring validated TLS Secret snapshot." + renewal_note(due), restored)
        return
    except FileNotFoundError:
        failures.append("Secret snapshot absent")
    except (Invalid, json.JSONDecodeError, UnicodeDecodeError):
        failures.append("Secret snapshot invalid")

    try:
        cert = pathlib.Path(config["cert_path"]).read_bytes()
        key = pathlib.Path(config["key_path"]).read_bytes()
        legacy = {"type": "kubernetes.io/tls", "metadata": {"name": NAME, "namespace": NAMESPACE},
                  "data": {"tls.crt": base64.b64encode(cert).decode(),
                           "tls.key": base64.b64encode(key).decode()}}
        restored, due = verify(legacy, legacy=True)
        output("restore", "Restoring validated legacy PEM backup with reconstructed issuer metadata."
               + renewal_note(due), restored)
        return
    except FileNotFoundError:
        failures.append("legacy PEM backup absent")
    except Invalid as exc:
        failures.append("legacy PEM backup invalid (" + str(exc) + ")")

    output("issue", "No usable TLS backup (" + "; ".join(failures)
           + "); cert-manager may request a new certificate.")


if __name__ == "__main__":
    main()
