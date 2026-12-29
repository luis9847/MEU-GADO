import hashlib
import io
from pathlib import Path
import tarfile
import tempfile
import unittest

from scripts.restore_preflight import TEST_REF, PROD_REF, target_parameters, verify_digest, verify_tar, verify_run


class PreflightTest(unittest.TestCase):
    def uri(self, user="postgres."+TEST_REF, host="aws-0-us-west-2.pooler.supabase.com", port=5432, extra=""):
        return f"postgresql://{user}:mock%40password@{host}:{port}/postgres{extra}"

    def test_accepts_test_pooler_only(self):
        p = target_parameters(self.uri(), TEST_REF)
        self.assertEqual(p["PGPASSWORD"], "mock@password")
        self.assertEqual(p["PGSSLMODE"], "verify-full")
        self.assertIn("read_only=on", p["PGOPTIONS"])

    def test_rejects_bad_targets(self):
        for uri, confirm in [
            (self.uri(), PROD_REF), (self.uri(user="postgres."+PROD_REF), TEST_REF),
            (self.uri(host="evil.example"), TEST_REF),
            (self.uri(host="aws-0-us-west-2.pooler.supabase.com.evil.example"), TEST_REF),
            (self.uri(port=6543), TEST_REF), (self.uri(extra="?host=evil.example"), TEST_REF),
            (self.uri(extra="?sslmode=disable"), TEST_REF),
            (self.uri(extra="?sslmode=require&sslmode=disable"), TEST_REF),
            (self.uri(extra="#bad"), TEST_REF),
            ("postgresql://postgres."+PROD_REF+":postgres."+TEST_REF+"@aws-0-us-west-2.pooler.supabase.com:5432/postgres",TEST_REF),
        ]:
            with self.subTest(uri=uri, confirm=confirm), self.assertRaises(ValueError):
                target_parameters(uri,confirm)

    def test_digest_accepts_then_rejects_tampering(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            a = d/"meu-gado-supabase-2026-12-29T12-00-00Z.tar.gz.enc"
            a.write_bytes(b"fake")
            (d/(a.name+".sha256")).write_text(hashlib.sha256(b"fake").hexdigest()+"  backup/"+a.name+"\n")
            self.assertEqual(verify_digest(d),a)
            a.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                verify_digest(d)

    def test_archive_allowlist(self):
        with tempfile.TemporaryDirectory() as tmp:
            for names, valid in [
                (["roles.sql","schema.sql","data.sql"],True),
                (["roles.sql","schema.sql","../data.sql"],False),
                (["roles.sql","schema.sql","data.sql","data.sql"],False),
                (["roles.sql","schema.sql"],False),
            ]:
                p=Path(tmp)/"archive.tar.gz"
                with tarfile.open(p,"w:gz") as t:
                    for n in names:
                        info=tarfile.TarInfo(n); info.size=1
                        t.addfile(info,io.BytesIO(b"x"))
                if valid:
                    verify_tar(p)
                else:
                    with self.assertRaises(ValueError):
                        verify_tar(p)

    def test_run_origin(self):
        run={"id":117,"conclusion":"success","status":"completed","head_branch":"main",
             "path":".github/workflows/supabase-backup.yml","repository":{"full_name":"luis9847/MEU-GADO"}}
        verify_run(run,"117","luis9847/MEU-GADO")
        for key,val in [("head_branch","other"),("conclusion","failure"),("path","other.yml"),("id",123)]:
            with self.assertRaises(ValueError):
                verify_run(dict(run,**{key:val}),"117","luis9847/MEU-GADO")

if __name__=="__main__":
    unittest.main()
