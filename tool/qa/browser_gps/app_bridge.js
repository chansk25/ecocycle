// Control channel only. navigator.geolocation is never replaced or patched.
(() => {
  if (location.origin !== __ECO_APP_ORIGIN__) return;
  const pending = new Map();
  const nonce = crypto.randomUUID();
  let sequence = 0, connected = false, state = {}, lastSeen = 0;
  const send = value => globalThis.__ecoCycleMockGpsSend(JSON.stringify({...value,nonce}));
  function badge() {
    if (!document.body) return;
    let node = document.getElementById('ecocycle-mock-gps-badge');
    if (!node) {
      node = document.createElement('div'); node.id = 'ecocycle-mock-gps-badge';
      Object.assign(node.style,{position:'fixed',right:'12px',bottom:'8px',zIndex:'2147483647',padding:'6px 10px',borderRadius:'12px',background:'#153d31',color:'#c7fce3',font:'12px Segoe UI, sans-serif',pointerEvents:'none'});
      document.body.appendChild(node);
    }
    node.textContent = connected && Date.now()-lastSeen>6000 ? 'Mock GPS companion disconnected' : state.ready ? 'SIMULATED GPS · Presentation browser' : 'Mock GPS browser · Ready';
  }
  Object.defineProperty(window,'ecoCycleMockGps',{configurable:false,value:{
    get connected(){return connected && Date.now()-lastSeen<6000},
    get stateJson(){return JSON.stringify(state)},
    request(action,payloadJson){
      if (!connected) return Promise.reject(new Error('The mock GPS companion is disconnected.'));
      return new Promise((resolve,reject)=>{
        const id=++sequence;
        const timer=setTimeout(()=>{pending.delete(id);reject(new Error('The mock GPS companion did not respond.'))},25000);
        pending.set(id,{resolve,reject,timer});
        try{send({id,action,payload:JSON.parse(payloadJson)})}catch(e){clearTimeout(timer);pending.delete(id);reject(e)}
      });
    },
    __receive(message){
      if(message.nonce!==nonce)return;
      if(message.state){state=message.state;connected=state.connected===true;lastSeen=Date.now();badge()}
      const request=pending.get(message.id);
      if(request){pending.delete(message.id);clearTimeout(request.timer);if(message.error)request.reject(new Error(message.error));else request.resolve(JSON.stringify(state))}
    }
  }});
  document.addEventListener('DOMContentLoaded',badge,{once:true});
  setInterval(badge,2000);
  send({id:0,action:'hello',payload:{}});
})();
