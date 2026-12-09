#!/usr/bin/env python3
"""Separa o arquivo de pareamento exportado pelo iloader em dois arquivos.

O iloader exporta um único .plist com as credenciais dos dois protocolos (Lockdown e
Remote Pairing). Nas versões Nightly recentes do SideStore isso dá o erro "The pairing file
format is ambiguous". Este script gera:

  RemotePairing-only.plist   só as chaves do Remote Pairing (é o que funcionou)
  Lockdown-only.plist        só as chaves do Lockdown

Uso:  python split_pairing.py caminho/do/arquivo.plist
Os dois arquivos novos são criados na mesma pasta. Eles dão acesso ao seu iPhone: não os envie
para ninguém e apague-os depois de importar no SideStore.
"""
import os
import plistlib
import sys

RP_KEYS = ["public_key", "private_key", "identifier", "alt_irk"]


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    src = sys.argv[1]
    with open(src, "rb") as f:
        data = plistlib.load(f)
    missing = [k for k in RP_KEYS if k not in data]
    if missing:
        sys.exit("Este arquivo não tem as chaves do Remote Pairing: " + ", ".join(missing))
    folder = os.path.dirname(os.path.abspath(src))
    rp = {k: data[k] for k in RP_KEYS + ["UDID"] if k in data}
    lockdown = {k: v for k, v in data.items() if k not in RP_KEYS}
    for name, content in (("RemotePairing-only.plist", rp), ("Lockdown-only.plist", lockdown)):
        path = os.path.join(folder, name)
        with open(path, "wb") as f:
            plistlib.dump(content, f)
        print("Criado:", path)


if __name__ == "__main__":
    main()
