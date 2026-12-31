import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const url = Deno.env.get("SUPABASE_URL")!;
const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const anon = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
const authClient = createClient(url, anon, { auth: { persistSession: false, autoRefreshToken: false } });
const headers = { "content-type":"application/json", "cache-control":"no-store", "access-control-allow-origin":"*", "access-control-allow-headers":"authorization, apikey, content-type, x-client-info", "access-control-allow-methods":"POST, OPTIONS" };
const reply=(status:number,body:unknown)=>new Response(JSON.stringify(body),{status,headers});
const enc=(b:Uint8Array)=>btoa(String.fromCharCode(...b));
const randomBytes=(n:number)=>crypto.getRandomValues(new Uint8Array(n));
const hex=(b:Uint8Array)=>Array.from(b,x=>x.toString(16).padStart(2,"0")).join("");
const normalize=(s:unknown)=>typeof s==="string"?s.trim():"";
const validPin=(s:string)=>/^\d{6,10}$/.test(s);
const validRecovery=(s:string)=>/^[a-f0-9]{64}$/i.test(s);
async function digest(s:string){return hex(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(s))));}
async function pinHash(pin:string,salt:string){
 const key=await crypto.subtle.importKey("raw",new TextEncoder().encode(pin),"PBKDF2",false,["deriveBits"]);
 const bits=await crypto.subtle.deriveBits({name:"PBKDF2",salt:Uint8Array.from(atob(salt),c=>c.charCodeAt(0)),iterations:310000,hash:"SHA-256"},key,256);
 return hex(new Uint8Array(bits));
}
function makePublicId(){const alphabet="ABCDEFGHJKLMNPQRSTUVWXYZ23456789";const b=randomBytes(10);return "GOST-"+Array.from(b,x=>alphabet[x%alphabet.length]).join("");}
async function issueMagic(email:string){
 const {data,error}=await admin.auth.admin.generateLink({type:"magiclink",email});
 if(error||!data.properties?.hashed_token)throw new Error("Could not issue session.");
 return data.properties.hashed_token;
}
async function createAuthUser(){
 const internal=crypto.randomUUID();
 const email=`${internal}@accounts.gost.invalid`;
 const password=hex(randomBytes(32));
 const {data,error}=await admin.auth.admin.createUser({email,password,email_confirm:true});
 if(error||!data.user)throw new Error("Could not create account.");
 return {user:data.user,email};
}
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers});
 if(req.method!=="POST")return reply(405,{error:"Method not allowed."});
 try{
  const body=await req.json(); const action=normalize(body?.action);
  if(action==="register"){
   const pin=normalize(body?.pin), recovery=normalize(body?.recovery_key);
   if(!validPin(pin)||!validRecovery(recovery))return reply(400,{error:"PIN must be 6–10 digits and recovery key must be 64 hex characters."});
   const {user,email}=await createAuthUser();
   const salt=enc(randomBytes(16));
   const [ph,rh]=await Promise.all([pinHash(pin,salt),digest(recovery)]);
   let publicId="";
   let saved=false;
   for(let attempt=0;attempt<5;attempt++){
    publicId=makePublicId();
    const {error}=await admin.from("gost_accounts").insert({id:user.id,public_id:publicId,pin_salt:salt,pin_hash:ph,recovery_key_hash:rh});
    if(!error){saved=true;break;}
    if(error.code!=="23505"){
     await admin.auth.admin.deleteUser(user.id);
     throw new Error("Could not save account.");
    }
   }
   if(!saved){
    await admin.auth.admin.deleteUser(user.id);
    throw new Error("Could not allocate a unique Gost ID.");
   }
   const {error:metadataError}=await admin.auth.admin.updateUserById(user.id,{user_metadata:{public_id:publicId}});
   if(metadataError)throw new Error("Could not attach the public account identifier.");
   const tokenHash=await issueMagic(email);
   return reply(201,{public_id:publicId,token_hash:tokenHash,recovery_key:recovery});
  }
  if(action==="login"||action==="recover"){
   const publicId=normalize(body?.public_id).toUpperCase();
   if(!/^GOST-[A-Z2-9]{10}$/.test(publicId))return reply(401,{error:"Invalid credentials."});
   // Throttle by account identity, never by client-controlled forwarding headers.
   // The same bucket covers PIN login and recovery-key authentication.
   const attemptKey=await digest("account:"+publicId);
   const {data:allowed,error:throttleError}=await admin.rpc("gost_login_throttle",{p_attempt_key:attemptKey,p_action:"check"});
   if(throttleError)throw new Error("Could not check login throttle.");
   if(allowed!==true)return reply(429,{error:"Try again later."});
   const {data:account}=await admin.from("gost_accounts").select("id,pin_salt,pin_hash,recovery_key_hash").eq("public_id",publicId).maybeSingle();
   let ok=false;
   if(account){
    if(action==="login"){
     const pin=normalize(body?.pin);
     if(validPin(pin))ok=(await pinHash(pin,account.pin_salt))===account.pin_hash;
    }else{
     const recovery=normalize(body?.recovery_key);
     const newPin=normalize(body?.new_pin);
     if(validRecovery(recovery)&&validPin(newPin))ok=(await digest(recovery))===account.recovery_key_hash;
     if(ok){
      const newSalt=enc(randomBytes(16));
      const newHash=await pinHash(newPin,newSalt);
      const {error:updateError}=await admin.from("gost_accounts").update({pin_salt:newSalt,pin_hash:newHash,updated_at:new Date().toISOString()}).eq("id",account.id);
      if(updateError)throw new Error("Could not reset PIN.");
     }
    }
   }
   if(!ok){
    const {data:stillAllowed,error:recordError}=await admin.rpc("gost_login_throttle",{p_attempt_key:attemptKey,p_action:"failure"});
    if(recordError)throw new Error("Could not record failed login.");
    if(stillAllowed!==true)return reply(429,{error:"Try again later."});
    return reply(401,{error:"Invalid credentials."});
   }
   const {error:clearThrottleError}=await admin.rpc("gost_login_throttle",{p_attempt_key:attemptKey,p_action:"success"});
   if(clearThrottleError)throw new Error("Could not clear login throttle.");
   if(!account)return reply(401,{error:"Invalid credentials."});
   const {data:userData,error:userError}=await admin.auth.admin.getUserById(account.id);
   if(userError||!userData.user?.email)return reply(401,{error:"Invalid credentials."});
   const {error:metadataError}=await admin.auth.admin.updateUserById(account.id,{
    user_metadata:{...(userData.user.user_metadata??{}),public_id:publicId},
   });
   if(metadataError)throw new Error("Could not update account metadata.");
   const tokenHash=await issueMagic(userData.user.email);
   return reply(200,{token_hash:tokenHash,public_id:publicId});
  }
  if(action==="me"){
   const authorization=req.headers.get("authorization")??"";
   const token=authorization.toLowerCase().startsWith("bearer ")?authorization.slice(7).trim():authorization.trim();
   if(!token)return reply(401,{error:"Authentication required."});
   const {data:userData,error:userError}=await authClient.auth.getUser(token);
   if(userError||!userData.user)return reply(401,{error:"Authentication required."});
   const {data:account,error:accountError}=await admin.from("gost_accounts")
    .select("public_id").eq("id",userData.user.id).maybeSingle();
   if(accountError||!account)return reply(404,{error:"Account not found."});
   return reply(200,{public_id:account.public_id});
  }
  return reply(400,{error:"Unknown action."});
 }catch(e){console.error("gost-accounts failure",e);return reply(500,{error:"Account operation failed."});}
});
