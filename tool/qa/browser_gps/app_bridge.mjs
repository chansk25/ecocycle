import { readFile } from 'node:fs/promises';

export function localAppUrl(value) {
  let url;
  try { url = new URL(value); } catch { throw new Error('Paste the full EcoCycle address from your browser.'); }
  if (url.protocol !== 'http:' || !['localhost','127.0.0.1'].includes(url.hostname) || url.username || url.password) {
    throw new Error('Use your local EcoCycle address, such as http://localhost:50869/#/subsystem.');
  }
  return url;
}

// The CDP binding only carries demo commands/status. It never reads app cookies,
// authentication storage, credentials or the DOM, and never patches GPS APIs.
export class AppBridge {
  constructor(cdp, sessionId, getState, execute) {
    this.cdp=cdp;this.sessionId=sessionId;this.getState=getState;this.execute=execute;
    this.contexts=new Map();this.current=null;this.origin=null;this.mainFrame=null;
  }
  async install() {
    await this.cdp.send('Runtime.enable',{},this.sessionId);
    await this.cdp.send('Runtime.addBinding',{name:'__ecoCycleMockGpsSend'},this.sessionId);
  }
  async open(value) {
    const url=localAppUrl(value);this.origin=url.origin;this.current=null;
    if(this.scriptId)await this.cdp.send('Page.removeScriptToEvaluateOnNewDocument',{identifier:this.scriptId},this.sessionId);
    const source=(await readFile(new URL('./app_bridge.js',import.meta.url),'utf8')).replace('__ECO_APP_ORIGIN__',JSON.stringify(url.origin));
    this.scriptId=(await this.cdp.send('Page.addScriptToEvaluateOnNewDocument',{source},this.sessionId)).identifier;
    await this.cdp.send('Browser.grantPermissions',{origin:url.origin,permissions:['geolocation']});
    await this.cdp.send('Page.navigate',{url:url.href},this.sessionId);
  }
  event(event) {
    if(event.sessionId!==this.sessionId)return;
    const p=event.params;
    if(event.method==='Page.frameNavigated'&&!p.frame.parentId){this.mainFrame=p.frame.id;this.current=null}
    if(event.method==='Runtime.executionContextCreated')this.contexts.set(p.context.id,p.context);
    if(event.method==='Runtime.executionContextDestroyed'){
      this.contexts.delete(p.executionContextId);if(this.current?.id===p.executionContextId)this.current=null;
    }
    if(event.method==='Runtime.executionContextsCleared'){this.contexts.clear();this.current=null}
    if(event.method==='Runtime.bindingCalled'&&p.name==='__ecoCycleMockGpsSend')void this.request(p);
  }
  async request(event) {
    const context=this.contexts.get(event.executionContextId);
    if(!context||context.origin!==this.origin||context.auxData?.isDefault!==true||context.auxData?.frameId!==this.mainFrame)return;
    if(event.payload.length>8192)return;
    let request;
    try{request=JSON.parse(event.payload)}catch{return}
    if(!Number.isSafeInteger(request.id)||request.id<0||typeof request.nonce!=='string'||request.nonce.length>100)return;
    if(request.action==='hello'){
      this.current={id:context.id,nonce:request.nonce};await this.reply({id:request.id,state:this.getState()});return;
    }
    if(this.current?.id!==context.id||this.current.nonce!==request.nonce)return;
    try{
      if(!['prepare','play','pause','restart','speed','finish'].includes(request.action))throw new Error('Unsupported mock GPS action.');
      await this.execute({...request.payload,action:request.action});
      await this.reply({id:request.id,state:this.getState()});
    }catch(error){await this.reply({id:request.id,error:error.message,state:this.getState()})}
  }
  async reply(message) {
    if(!this.current)return;
    const data=JSON.stringify({...message,nonce:this.current.nonce});
    try{await this.cdp.send('Runtime.evaluate',{
      expression:`window.ecoCycleMockGps?.__receive(${data})`,contextId:this.current.id,
      returnByValue:true,
    },this.sessionId)}catch{/* A normal app reload destroys its old context. */}
  }
  async push(){await this.reply({state:this.getState()})}
}
