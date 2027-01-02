"""The iPhone app's encrypted backup file, opened and made here a second time so that a mistake in the app shows (BackupCodec in DataSafetyView.swift)."""
import hashlib, secrets
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
HEAD = b"FLOWVOICE1"
def key(passphrase, salt): return AESGCM(hashlib.pbkdf2_hmac("sha256", passphrase.encode(), salt, 600_000, 32))
def open_(data, passphrase):
    assert data.startswith(HEAD), data[:20]
    salt, nonce = data[10:26], data[26:38]
    return key(passphrase, salt).decrypt(nonce, data[38:], None)
def seal(plain, passphrase):
    salt, nonce = secrets.token_bytes(16), secrets.token_bytes(12)
    return HEAD + salt + nonce + key(passphrase, salt).encrypt(nonce, plain, None)
