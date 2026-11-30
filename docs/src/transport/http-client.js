import {xlsxToCsv} from "./xlsx.js";
import {loadCsvStore} from "../core/csv-store.js";
import {parseCsv,encodeCsvRow} from "./csv.js";
import {parsePrometheusCensus} from "../core/prometheus-census.js";
export function normalizeCensus(text,modifiedAt){
 const rows=parseCsv(text);
 if(!rows.length)throw Error("Empty patient census");
 if(["PatientID","AdmissionDate","PatientName","Room"].every(k=>k in rows[0]))return text;
 const keys=["שם","חדר/מיטה","ימים"];
 if(!keys.every(k=>k in rows[0]))throw Error("Unrecognized Prometheus census headers");
 const parsed=parsePrometheusCensus(rows.map(r=>({PatientID:r["שם"],PatientName:r["חדר/מיטה"],AdmissionDate:r["ימים"]})),{modifiedAt});
 const columns=["PatientID","AdmissionDate","PatientName","Room","AdmissionStatus"];
 return encodeCsvRow(columns)+parsed.map(r=>encodeCsvRow(columns.map(k=>r[k]))).join("");
}
export function createHttpClient(fetcher=globalThis.fetch){
 async function response(path,options={}){
  let result;
  try { result=await fetcher("/api/"+path,{...options,cache:"no-store",headers:{"X-Discharge-Client":"1",...options.headers}}); } catch(e) { throw Object.assign(Error("Network failure: /api/"+path),{stage:path,code:"NETWORK",cause:e}); }
  if(!result.ok){let detail="";try{detail=await result.text();}catch{}const safe=/^[A-Za-z0-9 _:.()-]{1,160}$/.test(detail)?detail:"Response omitted";throw Object.assign(Error("Local server: "+result.status+" /api/"+path+" — "+safe),{stage:path,status:result.status,code:"HTTP_ERROR"});}
  return result;
 }
 async function request(path,options={}){return (await response(path,options)).text();}
 let temporary=null;
 function metadata(r){return {name:decodeURIComponent(r.headers?.get("X-File-Name")||""),modified:r.headers?.get("X-File-Modified")||""};}
 async function build(patients,records,meta){
  let normalized;
  try { normalized=normalizeCensus(patients,meta.modified?.slice(0,10)); } catch(e) { throw Object.assign(Error("Patient census parsing failed"),{stage:"normalize-census",code:"CSV_PARSE"}); }
  try { const store=loadCsvStore(normalized,records);store.fileMetadata=meta;return store; } catch(e) { throw Object.assign(Error("CSV store validation failed"),{stage:"validate-store",code:"CSV_VALIDATION"}); }
 }
 async function load(){
  const records=await response("records");
  const recordText=await records.text();
  if(temporary)return build(temporary.csv,recordText,{...temporary.meta,records:metadata(records)});
  const patients=await response("patients");
  return build(await patients.text(),recordText,{...metadata(patients),modified:metadata(patients).modified||patients.headers?.get("X-Census-Date"),records:metadata(records)});
 }
 return {request,load,clearTemporary(){temporary=null;},async importCensus(file,persist,onSaveFailure=()=>false){
  const id=crypto.randomUUID(),ext=file.name.split(".").at(-1).toLowerCase();
  let body=await file.arrayBuffer();
  if(ext==="xlsx"){try{body=new TextEncoder().encode(await xlsxToCsv(body));}catch(e){throw Error("XLSX parsing failed: "+e.message);}}
  else if(ext!=="csv")throw Error("Only CSV and XLSX files are supported");
  const headers={"X-Import-ID":id,"X-Import-Extension":"csv","Content-Type":"application/octet-stream"};
  const csv=await request("import",{method:"POST",headers,body});
  const records=await response("records");
  const d=new Date(file.lastModified),pad=n=>String(n).padStart(2,"0");
  const date=[d.getFullYear(),pad(d.getMonth()+1),pad(d.getDate())].join("-"),time=[pad(d.getHours()),pad(d.getMinutes()),pad(d.getSeconds())].join(":");
  const stamp=(date+time).replace(/[-:]/g,"");
  const meta={name:file.name,modified:date+" "+time,temporary:!persist,records:metadata(records)};
  const candidate=await build(csv,await records.text(),meta);
  try { await request("import-commit",{method:"POST",headers:{"X-Import-ID":id,"X-Import-Persist":persist?"1":"0","X-Import-Modified":stamp}}); }
  catch(err){if(!persist||!await onSaveFailure(err))throw err;persist=false;}
  meta.temporary=!persist;
  temporary=persist?null:{csv,meta};
  return persist?load():candidate;
 }};
}
