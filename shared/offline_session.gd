extends RefCounted

## Offline identities never overlap the gateway's hexadecimal account IDs.
const OWNER := "offline-local"
const NAME := "Offline player"


static func valid_hex(value: Variant) -> bool:
	if not value is String or value.length() != 64:
		return false
	for character in value:
		if not character in "0123456789abcdef":
			return false
	return true


static func proof(secret: String, challenge: String) -> String:
	if not valid_hex(secret) or not valid_hex(challenge):
		return ""
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, secret.hex_decode(), challenge.hex_decode()).hex_encode()


static func matches(secret: String, challenge: String, candidate: Variant) -> bool:
	if not valid_hex(secret) or not valid_hex(challenge) or not valid_hex(candidate):
		return false
	return Crypto.new().constant_time_compare(proof(secret, challenge).hex_decode(), candidate.hex_decode())
