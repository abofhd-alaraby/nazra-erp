import json, sys
def load(p): return [json.loads(l) for l in open(p) if l.strip()]
def pairs(rows,k):
    d={}
    for r in rows: d.setdefault(k(r),[]).append(r)
    return d
res={}
lv=set(r['table'] for r in load('live/relflags.jsonl')); lo=set(r['table'] for r in load('local/relflags.jsonl'))
res['relations live-only']=sorted(lv-lo); res['relations local-only']=sorted(lo-lv)
K=lambda r:(r['table'],r['name'])
L=pairs(load('live/columns.jsonl'),K); O=pairs(load('local/columns.jsonl'),K)
cd=[]
for k in L:
    if k not in O: cd.append((k,'missing')); continue
    a,b=L[k][0],O[k][0]
    for f in ('type','notnull','default'):
        if (a.get(f) or '')!=(b.get(f) or ''): cd.append((k,f,a.get(f),b.get(f)))
for k in O:
    if k not in L: cd.append((k,'local-only'))
res['column diffs']=cd
for name in ('constraints','indexes','triggers'):
    lv2=set((r['table'],r['name']) for r in load(f'live/{name}.jsonl')); lo2=set((r['table'],r['name']) for r in load(f'local/{name}.jsonl'))
    res[name+' live-only']=sorted(lv2-lo2); res[name+' local-only']=sorted(lo2-lv2)
K=lambda r:(r['schema'],r['name'],r['args'])
L=pairs(load('live/functions.jsonl'),K); O=pairs(load('local/functions.jsonl'),K)
res['functions live-only']=sorted('.'.join(k) for k in L if k not in O)
res['functions local-only']=sorted('.'.join(k) for k in O if k not in L)
res['function bodies differing']=sorted('.'.join(k) for k in L if k in O and L[k][0]['body_md5']!=O[k][0]['body_md5'])
K=lambda r:(r['table'],r['grantee'],r['privilege'])
SL=set(map(K,load('live/table_grants.jsonl'))); SO=set(map(K,load('local/table_grants.jsonl')))
res['table grants live-only']=sorted(SL-SO); res['table grants local-only']=sorted(SO-SL)
K=lambda r:(r['routine'],r['grantee'],r['privilege'])
SL=set(map(K,load('live/routine_grants.jsonl'))); SO=set(map(K,load('local/routine_grants.jsonl')))
res['routine grants live-only']=sorted(SL-SO); res['routine grants local-only']=sorted(SO-SL)
L2={r['name']:r for r in load('live/sequences.jsonl')}; O2={r['name']:r for r in load('local/sequences.jsonl')}
res['sequences live-only']=sorted(set(L2)-set(O2)); res['sequences local-only']=sorted(set(O2)-set(L2))
res['sequence attr diffs']=[(n,[f for f in ('inc','start','min','max','cache','cycle','acl') if (L2[n].get(f) or '')!=(O2[n].get(f) or '')]) for n in sorted(set(L2)&set(O2)) if any((L2[n].get(f) or '')!=(O2[n].get(f) or '') for f in ('inc','start','min','max','cache','cycle','acl'))]
K=lambda r:(r['table'],r['name'])
L=pairs(load('live/policies.jsonl'),K); O=pairs(load('local/policies.jsonl'),K)
pd=[]
for k in L:
    if k not in O: pd.append((k,'missing')); continue
    a,b=L[k][0],O[k][0]
    for f in ('cmd','permissive','roles','qual','with_check'):
        if (a.get(f) or '')!=(b.get(f) or ''): pd.append((k,f,a.get(f),b.get(f)))
for k in O:
    if k not in L: pd.append((k,'local-only'))
res['policy diffs']=pd
Lt={r['schema']+'.'+r['name']:r for r in load('live/types.jsonl')}; Ot={r['schema']+'.'+r['name']:r for r in load('local/types.jsonl')}
res['types live-only']=sorted(set(Lt)-set(Ot)); res['types local-only']=sorted(set(Ot)-set(Lt))
res['type label diffs']=[n for n in set(Lt)&set(Ot) if (Lt[n].get('labels') or [])!=(Ot[n].get('labels') or [])]
total=sum(len(v) for v in res.values())
for k in sorted(res):
    if res[k]: print(f'{k}: {len(res[k])}')
print('TOTAL DIFFS:', total)
import pickle; pickle.dump(res, open('/tmp/diff_res.pkl','wb'))
if len(sys.argv)>1 and sys.argv[1]=='v':
    for k in sorted(res):
        if res[k]:
            print('\n---',k)
            for x in res[k][:40]: print('   ',x)
