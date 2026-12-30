import io
from pathlib import Path
import tarfile
import tempfile
import unittest

from scripts.recovery_inventory import inspect_tar


class InventoryTest(unittest.TestCase):
    def archive(self, root, data):
        p = Path(root) / "backup.tar.gz"
        with tarfile.open(p, "w:gz") as a:
            for name, body in {
                "roles.sql": b'CREATE ROLE example;',
                "schema.sql": b'CREATE EXTENSION pg_net; CREATE POLICY test ON example USING (true);',
                "data.sql": data,
            }.items():
                info = tarfile.TarInfo(name)
                info.size = len(body)
                a.addfile(info, io.BytesIO(body))
        return p

    def test_counts_schema_groups_without_returning_data(self):
        with tempfile.TemporaryDirectory() as root:
            p = self.archive(root, b'COPY "auth"."users" (id) FROM stdin;\nsecret-example\n\\.\nCOPY public.example (id) FROM stdin;\n\\.\n')
            flags, groups, nonempty, blocks = inspect_tar(p)
            self.assertEqual(groups, {"auth", "public"})
            self.assertEqual(nonempty, {"auth"})
            self.assertEqual(blocks, 2)
            self.assertTrue(flags["external_indicators"])
            self.assertTrue(flags["rls_policies"])
            self.assertNotIn("secret-example", str((flags, groups, nonempty, blocks)))

    def test_rejects_incomplete_copy(self):
        with tempfile.TemporaryDirectory() as root:
            p = self.archive(root, b'COPY auth.users (id) FROM stdin;\nsample\n')
            with self.assertRaises(ValueError):
                inspect_tar(p)

    def test_rejects_unsupported_insert(self):
        with tempfile.TemporaryDirectory() as root:
            p = self.archive(root, b'INSERT INTO public.example VALUES (1);\n')
            with self.assertRaises(ValueError):
                inspect_tar(p)


if __name__ == "__main__":
    unittest.main()
