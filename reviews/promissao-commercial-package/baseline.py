"""Prepare a production-shaped *synthetic* baseline for the package only.
Nothing from this generated file is included in the release artifact.
"""
from pathlib import Path
root=Path(__file__).resolve().parents[1]/"promissao-pre-acceptance"
def read(name):return (root/name).read_text()
a=read("signature.fixture.sql")
anchor="ALTER TABLE public.neroxa_proposals ADD COLUMN IF NOT EXISTS custom_scope jsonb;"
assert a.count(anchor)==1
a=a.split(anchor)[0].replace("BEGIN;\n","",1)
b=read("catalog.fixture.sql").replace("BEGIN;\n","",1)
print(read("baseline.fixture.sql"),read("official.fixture.sql"),read("triggers.fixture.sql"),a,read("native-preparation.fixture.sql"),b,sep="\n")
print("""ALTER TABLE public.neroxa_proposals DROP COLUMN custom_scope,DROP COLUMN custom_scope_version;
ALTER TABLE public.neroxa_contracts DROP COLUMN custom_scope,DROP COLUMN custom_scope_version;
""")
