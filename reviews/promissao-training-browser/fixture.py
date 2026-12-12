"""Use the already tested commercial chain and open only a synthetic training window.
A committed fixture is required for independent browser requests. CI database only.
"""
from pathlib import Path
root=Path(__file__).resolve().parents[1]/'promissao-pre-acceptance'
names=['baseline.fixture.sql','official.fixture.sql','triggers.fixture.sql','lifecycle.review.sql','signature.fixture.sql','signature.review.sql','transport.review.sql','preparation.review.sql','native-preparation.fixture.sql','native-preparation.review.sql','signature.test.sql','preparation.test.sql','conversion.review.sql','operational-review.review.sql','training.review.sql']
for name in names:
    print((root/name).read_text())
s=(root/'training.test.sql').read_text()
anchor='CREATE TEMP TABLE training_claims AS SELECT claims FROM bridge_fixture;'
assert s.count(anchor)==1
print(s.split(anchor)[0])
print("SET CONSTRAINTS ALL IMMEDIATE; COMMIT;")
print("SELECT 'PROMISSAO_BROWSER_FIXTURE_COMMITTED';")
