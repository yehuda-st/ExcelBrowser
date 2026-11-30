import {randomUUID} from "node:crypto";
import {parseCsv,encodeCsvRow} from "../docs/src/transport/csv.js";
import {CSV_RECORD_COLUMNS as columns} from "../docs/src/core/csv-record-schema.js";
const key=p=>JSON.stringify([p.PatientID,p.AdmissionDate]);
function date(s){return typeof s==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(s)&&Number.isFinite(Date.parse(s))&&new Date(s).toISOString().slice(0,10)===s;}
function patients(input,update=false){
 if(!Array.isArray(input?.patients))throw Error("patients array required");
 const seen=new Set();
 for(const p of input.patients){
  if(typeof p?.PatientID!=="string"||!p.PatientID.trim()||!date(p.AdmissionDate)||update&&p.DischargeDate!==""&&!date(p.DischargeDate))throw Error("Invalid patient key or date");
  if(p.PatientName!==undefined&&typeof p.PatientName!=="string")throw Error("Invalid PatientName");
  if(seen.has(key(p)))throw Error("Duplicate patient key");seen.add(key(p));
 }
 return input.patients;
}
function index(csv){
 const header=parseCsv(csv.replace(/\r?\n[\s\S]*$/,"")+"\n"+encodeCsvRow(columns));
 if(header.length!==1||JSON.stringify(Object.keys(header[0]))!==JSON.stringify(columns))throw Error("Invalid record header");
 const map=new Map(),ids=new Set();
 for(const r of parseCsv(csv)){if(!r.RecordID||ids.has(r.RecordID))throw Error("Invalid record ID");ids.add(r.RecordID);map.set(key(r),r);}
 return map;
}
export function queryDischarges(csv,input){const map=index(csv);return {patients:patients(input).map(p=>({...p,record:map.get(key(p))??null}))};}
export function updateDischarges(csv,input,{now=new Date(),uuid=randomUUID}={}){
 if(typeof input?.signer!=="string"||!input.signer.trim())throw Error("signer required");
 const list=patients(input,true),map=index(csv),rows=[],results=[];
 for(const p of list){
  const old=map.get(key(p));
  const cancel=p.DischargeDate==="", active=old&&old.DischargeDate&&!["1","true","yes"].includes(old.Cancelled.toLowerCase());
  if(cancel?!active:active&&old.DischargeDate===p.DischargeDate){results.push({...p,status:"unchanged",record:old});continue;}
  const record={RecordID:uuid(),PatientID:p.PatientID,AdmissionDate:p.AdmissionDate,DischargeDate:p.DischargeDate,Cancelled:cancel?"1":"",NoticeAt:"",Recipient:"",Messenger:"",Remarks:"",Signer:input.signer.trim(),SignedAt:now.toISOString(),PatientName:p.PatientName??old?.PatientName??"",Room:old?.Room??""};
  rows.push(record);results.push({...p,status:"appended",record});
 }
 return {append:rows.length?(/\r$|\n$/.test(csv)?"":"\r\n")+rows.map(r=>encodeCsvRow(columns.map(c=>r[c]))).join(""):"",result:{appended:rows.length,unchanged:list.length-rows.length,patients:results}};
}
