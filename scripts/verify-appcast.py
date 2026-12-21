#!/usr/bin/env python3
"""Comprueba el appcast de Sparkle antes de publicar, solo con la clave PÚBLICA que lleva la app.

    scripts/verify-appcast.py <carpeta con appcast.xml, .dmg y .delta> <versión> [clave pública en base64]

Falla si el appcast no va firmado, si no ofrece <versión>, o si el .dmg o algún delta no tienen una firma EdDSA
válida para esa clave (por defecto, Resources/sparkle-public-key.txt). Así una clave privada que no corresponda a la
de la app no puede dar un release que nadie podría instalar: Sparkle lo rechazaría en cada Mac.
Usa OpenSSL 3 (variable OPENSSL; en macOS, el de Homebrew: LibreSSL no sabe Ed25519).
"""
import base64
import os
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
# Cabecera DER de una clave pública Ed25519 (SubjectPublicKeyInfo); detrás van sus 32 bytes.
ED25519_SPKI = bytes.fromhex("302a300506032b6570032100")


def fail(message):
    print(f"verify-appcast: {message}", file=sys.stderr)
    sys.exit(1)


def verify(openssl, public_der, data, signature_b64, what):
    with tempfile.TemporaryDirectory() as tmp:
        paths = {name: os.path.join(tmp, name) for name in ("key.der", "data", "sig")}
        open(paths["key.der"], "wb").write(public_der)
        open(paths["data"], "wb").write(data)
        try:
            signature = base64.b64decode(signature_b64, validate=True)
        except ValueError:
            fail(f"la firma de {what} no es base64 válido")
        if len(signature) != 64:
            fail(f"la firma de {what} no tiene 64 bytes")
        open(paths["sig"], "wb").write(signature)
        result = subprocess.run([openssl, "pkeyutl", "-verify", "-pubin", "-keyform", "DER", "-inkey", paths["key.der"],
                                 "-rawin", "-in", paths["data"], "-sigfile", paths["sig"]], capture_output=True, text=True)
        if result.returncode != 0:
            fail(f"firma no válida para {what}: {result.stdout.strip()} {result.stderr.strip()}")
    print(f"verify-appcast: firma correcta: {what}")


def main():
    if len(sys.argv) < 3:
        fail("uso: verify-appcast.py <carpeta> <versión> [clave pública]")
    folder, version = sys.argv[1], sys.argv[2]
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    public_b64 = sys.argv[3] if len(sys.argv) > 3 else open(os.path.join(root, "Resources", "sparkle-public-key.txt")).read()
    try:
        public = base64.b64decode(public_b64.strip(), validate=True)
    except ValueError:
        fail("la clave pública no es base64 válido")
    if len(public) != 32:
        fail("la clave pública no tiene 32 bytes")
    public_der = ED25519_SPKI + public
    openssl = os.environ.get("OPENSSL", "openssl")

    raw = open(os.path.join(folder, "appcast.xml"), "rb").read()
    # Igual que Sparkle (SPUExtractSignedFeed.m): la firma va en el último «<!-- sparkle-signatures:\n … -->» y
    # cubre exactamente todo lo que hay antes de ese comentario; la longitud anotada tiene que coincidir.
    prefix = raw.rfind(b"<!-- sparkle-signatures:\n")
    if prefix < 0:
        fail("el appcast no va firmado")
    suffix = raw.find(b"-->", prefix)
    if suffix < 0:
        fail("el comentario de la firma no se cierra")
    if raw[suffix + 3:].strip():
        fail("el appcast tiene contenido después de la firma")
    content = raw[:prefix]
    fields = {}
    for line in raw[prefix + len(b"<!-- sparkle-signatures:\n"):suffix].decode("utf-8").splitlines():
        for key in ("edSignature:", "length:"):
            if line.startswith(key):
                fields[key] = line[len(key):].strip()
    if "edSignature:" not in fields or fields.get("length:") != str(len(content)):
        fail("la firma del appcast no cubre exactamente su contenido")
    verify(openssl, public_der, content, fields["edSignature:"], "appcast.xml")

    channel = ET.fromstring(content).find("channel")
    items = channel.findall("item") if channel is not None else []
    item = next((i for i in items if i.findtext(f"{SPARKLE}version") == version), None)
    if item is None:
        fail(f"el appcast no ofrece la versión {version}")

    enclosures = [item.find("enclosure")] + item.findall(f"{SPARKLE}deltas/enclosure")
    if enclosures[0] is None:
        fail("la versión no tiene .dmg")
    for enclosure in enclosures:
        url = enclosure.get("url", "")
        name = os.path.basename(url)
        signature = enclosure.get(f"{SPARKLE}edSignature")
        if not signature:
            fail(f"{name} no lleva firma EdDSA")
        path = os.path.join(folder, name)
        if not os.path.isfile(path):
            fail(f"falta {name} junto al appcast")
        data = open(path, "rb").read()
        if str(len(data)) != enclosure.get("length"):
            fail(f"{name}: el tamaño no coincide con el appcast")
        verify(openssl, public_der, data, signature, name)


if __name__ == "__main__":
    main()
