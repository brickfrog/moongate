"""Prepare a held-out suite or score completed recordings. No network or API key."""
from pathlib import Path
import argparse
import hashlib
import json
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = Path.cwd()
sys.path.insert(0, str(ROOT / 'examples/authoring'))
import run as fixture

PRODUCT = 'd49225fb4b6018cca9aea52b7cf7f30de498a4fc'
PREVIEW = 'a9ad4fc865828e3ebd85c7a673dbe7c327d7286c9813277cf7760ec73ddbd3cc'
CLI = ['node', ROOT/'dist/moongate.js']
RULE = 'no_runtime_rule_authoring'
LABELS = ('violation','compliant','insufficient_evidence')


def prepare(repo):
    assert fixture.git(ROOT,'rev-parse','HEAD').strip() == PRODUCT
    repo.mkdir()
    fixture.prepare(repo, HERE)
    (repo/'.moongate.cases.json').write_bytes((HERE/'cases.json').read_bytes())
    policy=(ROOT/'.moongate.json').read_bytes()
    (repo/'.moongate.json').write_bytes(policy)
    oid=fixture.snapshot(repo,'candidate.json',policy.decode())
    (repo/'original.oid').write_text(oid)
    candidate=json.loads(policy)
    rule,=candidate['rules']
    assert rule['id']==RULE and rule['severity']=='advisory'
    assert rule['thresholds']==dict(min_probability=0.9,min_confidence=0.8)
    rule['thresholds']=dict(min_probability=0.78,min_confidence=0.67)
    (repo/'candidate.json').write_text(json.dumps(candidate)+'\n')
    preview=subprocess.check_output([*CLI,'record','--format','json'],cwd=repo,env=fixture.ENV)
    assert preview==(HERE/'plan.json').read_bytes()
    assert hashlib.sha256(preview).hexdigest()==PREVIEW
    assert json.loads(preview)['needed']==36
    print('Verified the 12 frozen requests and three repeats.')


def score(repo):
    recordings=json.loads((repo/'.moongate.answers.json').read_bytes())['recordings']
    plan=json.loads((HERE/'plan.json').read_bytes())
    assert recordings.keys()<={r['sha256'] for r in plan['requests']}
    total=0
    for digest,rows in recordings.items():
        assert 1<=len(rows)<=3
        for r in rows:
            assert r['model']=='jev-1.13.0'
            assert r['answers'].keys()=={RULE}
            ans=r['answers'][RULE]
            assert ans['choice'] in LABELS
            data=[r['input_tokens'],ans['confidence'],*[ans['probabilities'][l] for l in LABELS]]
            assert all(type(n) in (float,int) and 0<=n<=65536 for n in data)
            print('OBS',digest,ans['choice'],*data,flush=True)
            total+=1
    assert total==36
    args=['replay','--against',(repo/'original.oid').read_text(),'--config','candidate.json','--format','json']
    outcome=subprocess.run([*CLI,*args],cwd=repo,env=fixture.ENV,capture_output=True)
    assert outcome.returncode in (0,1)
    report=json.loads(outcome.stdout)
    assert report['changed_cases']==0 and report['missing_answers']==0
    for key in ['previous_scores','scores']:
        stats=report[key][RULE]
        assert stats['scored']==12 and stats['runs']==36
        print(key, json.dumps(stats,sort_keys=True))
    print('Total input tokens',sum(row['input_tokens'] for rows in recordings.values() for row in rows))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode',choices=('prepare','score'))
    parser.add_argument('repo',type=Path)
    args=parser.parse_args()
    (prepare if args.mode=='prepare' else score)(args.repo.resolve())
