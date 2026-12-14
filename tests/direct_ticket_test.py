"""Direct joins do not require a registered game server."""
import importlib.util
import pathlib
import secrets
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor

spec = importlib.util.spec_from_file_location(
    "account_server", pathlib.Path(__file__).resolve().parents[1] /
    "applications/account_server/account_server.py")
accounts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(accounts)


class DirectTickets(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.store = accounts.Store(str(pathlib.Path(self.directory.name) / "accounts.sqlite3"))
        self.session = self.store.dispatch("/register", {
            "email": "direct@example.test", "password": "Direct ticket fixture 2026"}, "")["session"]
        self.proof = secrets.token_hex(32)

    def issue(self):
        return self.store.dispatch("/direct-ticket", {
            "challenge": accounts.digest(self.proof)}, self.session)["ticket"]

    def redeem(self, ticket, proof=None):
        return self.store.dispatch("/direct-redeem", {
            "ticket": ticket, "proof": proof or self.proof}, "")

    def test_unregistered_and_single_use(self):
        value = self.issue()
        with self.assertRaises(accounts.ApiError):
            self.redeem(value, secrets.token_hex(32))
        self.assertEqual(set(self.redeem(value)), {"account_id", "name"})
        with self.assertRaises(accounts.ApiError):
            self.redeem(value)

    def test_expired_and_revoked(self):
        value = self.issue()
        with self.store.db() as conn:
            conn.execute("UPDATE direct_tickets SET expires=0")
        with self.assertRaises(accounts.ApiError):
            self.redeem(value)
        value = self.issue()
        self.store.dispatch("/logout", {}, self.session)
        with self.assertRaises(accounts.ApiError):
            self.redeem(value)
        with self.assertRaises(accounts.ApiError):
            self.issue()

    def test_concurrent_redeem(self):
        value = self.issue()
        def attempt(_index):
            try:
                self.redeem(value)
                return True
            except accounts.ApiError:
                return False
        with ThreadPoolExecutor(max_workers=2) as workers:
            self.assertEqual(sum(workers.map(attempt, range(2))), 1)

    def test_bad_challenge(self):
        with self.assertRaises(accounts.ApiError):
            self.store.dispatch("/direct-ticket", {"challenge": "invalid"}, self.session)


if __name__ == "__main__":
    unittest.main()
