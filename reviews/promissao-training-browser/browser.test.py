"""Real reviewed SQL through the actual React Master component, synthetic auth/HTTP only."""
import json,os,re,shutil,subprocess,sys,time
from pathlib import Path
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright,expect
bundle=Path(sys.argv[1])
container=os.environ['PG_CONTAINER']
assert re.fullmatch('[a-f0-9]{12,64}',container)
cid='70000000-0000-4000-8000-000000000004'
def lit(s):return "'"+str(s).replace("'","''")+"'"
def db(statement,fail=False):
    r=subprocess.run(['docker','exec','-i',container,'psql','-X','-qAt','-U','postgres','-d','promissao_browser','-v','ON_ERROR_STOP=1'],input=statement,text=True,capture_output=True,timeout=20)
    if r.returncode:
        if fail:return None
        raise AssertionError(r.stderr)
    return json.loads(r.stdout.strip())
def claims(actor=2):
    assert actor in (1,2,3)
    return dict(sub=f'10000000-0000-4000-8000-00000000000{actor}',session_id=f'20000000-0000-4000-8000-00000000000{actor}',role='authenticated',aud='authenticated',iss='https://iefaoaqzltvpfabyeelj.supabase.co/auth/v1',aal='aal2',exp=int(time.time())+3600)
def dispatch(p,actor=2,fail=False,zone='UTC'):
    assert p['id']==cid and p['action'] in ('training_snapshot','training_tv','training_quote','training_create','training_advance','review_contract')
    assert zone in ('UTC','America/Sao_Paulo','Asia/Tokyo')
    return db("BEGIN; SET LOCAL TIME ZONE "+lit(zone)+"; SET LOCAL ROLE service_role; SELECT public.neroxa_custom_commercial_dispatch_v1("+lit(json.dumps(claims(actor)))+"::jsonb,"+lit(p['action'])+","+lit(cid)+"::uuid,"+lit(json.dumps(p['payload']))+"::jsonb); COMMIT;",fail)
snap={'id':cid,'action':'training_snapshot','payload':{}}
# The fixture is signed in America/Sao_Paulo; read in three fresh connections.
packet={'id':cid,'action':'review_contract','payload':{}}
canonical=dispatch(packet,zone='UTC')
assert canonical['issued_at'].endswith('+00:00')
for zone in ('UTC','America/Sao_Paulo','Asia/Tokyo'):
    assert dispatch(packet,zone=zone)==canonical
    assert dispatch(snap,zone=zone)['orders']==[]
assert dispatch(snap,3,True) is None
print('PROMISSAO_CROSS_SESSION_PACKET_PASS',flush=True)
files={'/'+p.relative_to(bundle).as_posix():p for p in bundle.rglob('*') if p.is_file()}
index=[p for p in files.values() if p.name=='index.html']
assert len(index)==1
files['/']=index[0]
calls=[];errors=[];blocked=[];lost=[False];creates=[]
def handler(route):
    u=urlparse(route.request.url)
    if u.scheme!='https' or u.netloc!='training.invalid':
        blocked.append(route.request.url);route.abort();return
    if route.request.method=='GET' and u.path in files:
        p=files[u.path]
        route.fulfill(status=200,content_type={'.html':'text/html','.js':'text/javascript','.css':'text/css'}.get(p.suffix,'application/octet-stream'),body=p.read_bytes());return
    if u.path=='/favicon.ico':route.fulfill(status=204,body='');return
    if u.path!='/__training_lab' or route.request.method!='POST':
        blocked.append(route.request.url);route.abort();return
    assert route.request.headers.get('authorization')=='Bearer synthetic-training-token'
    p=route.request.post_data_json
    calls.append(p['action'])
    result=dispatch(p,fail=True)
    if result is None:route.fulfill(status=403,body='Denied');return
    if p['action']=='training_tv':
        assert all(set(row)=={'number','status'} for row in result['orders'])
    if p['action']=='training_create':
        creates.append(p['payload'])
        if not lost[0]:
            lost[0]=True
            route.abort();return
    route.fulfill(status=200,content_type='application/json',body=json.dumps(result))
with sync_playwright() as pw:
    chrome=shutil.which('google-chrome') or shutil.which('chromium') or shutil.which('chromium-browser')
    assert chrome
    b=pw.chromium.launch(executable_path=chrome,headless=True,args=['--no-sandbox','--disable-background-networking','--disable-background-timer-throttling','--disable-renderer-backgrounding'])
    contexts=[]
    def page(width,height):
        ctx=b.new_context(viewport={'width':width,'height':height},service_workers='block')
        contexts.append(ctx);ctx.route('**/*',handler)
        p=ctx.new_page();p.on('pageerror',lambda e:errors.append(str(e)))
        p.goto('https://training.invalid/')
        expect(p.get_by_role('button',name='Central',exact=True)).to_be_visible(timeout=20000)
        return p
    central=page(390,844)
    kitchen=page(1366,768);kitchen.get_by_role('button',name='Cozinha',exact=True).click()
    tv=page(1920,1080);tv.get_by_role('button',name='TV',exact=True).click()
    central.bring_to_front()
    central.get_by_text('NEROXA Assist',exact=True).click()
    central.get_by_role('textbox',name='Cole ou digite a mensagem do cliente').fill('2 pizzas calabresa grande e meia frango meia calabresa grande')
    central.get_by_role('button',name='Interpretar pedido').click()
    central.get_by_role('button',name='Conferir e adicionar itens ao carrinho').click()
    expect(central.get_by_role('button',name='Registrar pedido fictício')).to_be_enabled(timeout=10000)
    central.get_by_role('button',name='Registrar pedido fictício').click()
    expect(central.get_by_role('button',name='Recuperar mesmo pedido')).to_be_enabled(timeout=15000)
    assert lost[0] and len(dispatch(snap)['orders'])==1
    central.reload()
    expect(central.get_by_role('button',name='Recuperar mesmo pedido')).to_be_enabled(timeout=20000)
    central.get_by_role('button',name='Recuperar mesmo pedido').click()
    expect(central.get_by_text('Registro de treinamento conferido.',exact=True)).to_be_visible(timeout=15000)
    assert len(creates)==2 and creates[0]==creates[1]
    assert creates[0]['items']==[{'product':'calabresa','quantity':2},{'product':'meio-a-meio','quantity':1}]
    assert len(dispatch(snap)['orders'])==1
    central.get_by_role('button',name='Confirmar',exact=True).click()
    expect(central.get_by_role('heading',name='#1 · Confirmado')).to_be_visible(timeout=15000)
    kitchen.bring_to_front()
    expect(kitchen.get_by_role('button',name='Iniciar preparo')).to_be_visible(timeout=20000)
    kitchen.get_by_role('button',name='Iniciar preparo').click()
    expect(kitchen.get_by_role('button',name='Marcar pronto')).to_be_visible(timeout=15000)
    kitchen.get_by_role('button',name='Marcar pronto').click()
    expect(kitchen.get_by_role('heading',name='#1 · Pronto')).to_be_visible(timeout=15000)
    tv.bring_to_front()
    expect(tv.get_by_role('region',name='TV de treinamento').get_by_text('Pronto',exact=True)).to_be_visible(timeout=20000)
    central.bring_to_front()
    expect(central.get_by_role('heading',name='#1 · Pronto')).to_be_visible(timeout=20000)
    assert dispatch(snap)['orders'][0]['status']=='READY'
    central.evaluate('window.labLogout()')
    expect(central.get_by_role('button',name='Consultar com minha sessão')).to_be_visible(timeout=10000)
    # Revoke the actual disposable training window, not a mock UI flag.
    db("DO $lab$ BEGIN PERFORM set_config('request.jwt.claims',"+lit(json.dumps(claims(1)))+",true); PERFORM neroxa_preacceptance.close_training("+lit(cid)+"::uuid); END $lab$; SELECT 'true'::jsonb;")
    # Use a separate statement with clean JSON output for the revocation readback.
    assert db("SELECT to_jsonb(revoked_at IS NOT NULL) FROM neroxa_preacceptance.training_windows WHERE contract_id="+lit(cid)) is True
    kitchen.bring_to_front()
    expect(kitchen.get_by_role('button',name='Consultar com minha sessão')).to_be_visible(timeout=20000)
    assert not blocked and not errors,(blocked,errors)
    for ctx in contexts:ctx.close()
    b.close()
assert db("SELECT jsonb_build_object('orders',(SELECT count(*) FROM neroxa_preacceptance.training_orders),'subscriptions',(SELECT count(*) FROM public.neroxa_subscriptions),'billing',(SELECT count(*) FROM public.neroxa_billing_records),'jobs',(SELECT count(*) FROM public.neroxa_provisioning_jobs),'members',(SELECT count(*) FROM public.neroxa_instance_members))")=={'orders':1,'subscriptions':0,'billing':0,'jobs':0,'members':0}
print('PROMISSAO_MASTER_BROWSER_SQL_PASS')
