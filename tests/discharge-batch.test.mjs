import test from "node:test";
import assert from "node:assert/strict";
import {updateDischarges,queryDischarges} from "../batch/discharge-batch.mjs";
import {CSV_RECORD_COLUMNS as columns} from "../docs/src/core/csv-record-schema.js";
import {encodeCsvRow} from "../docs/src/transport/csv.js";
const csv=encodeCsvRow(columns),p={PatientID:"000000001",AdmissionDate:"2026-11-10",DischargeDate:"2026-12-03",PatientName:"בדיקה"};
test("append, query, unchanged and distinct admissions",()=>{
 const input={signer:"רופא",patients:[p]},a=updateDischarges(csv,input);
 assert.equal(a.result.appended,1);
 const next=csv+a.append;
 assert.equal(queryDischarges(next,input).patients[0].record.PatientID,p.PatientID);
 assert.equal(updateDischarges(next,input).append,"");
 const b=updateDischarges(next,{...input,patients:[{...p,DischargeDate:"2026-12-04"}]});
 assert.equal(queryDischarges(next+b.append,input).patients[0].record.DischargeDate,"2026-12-04");
 assert.equal(queryDischarges(next,{patients:[{...p,AdmissionDate:"2026-11-11"}]}).patients[0].record,null);
});
test("reject invalid batch before writing",()=>{
 for(const patients of [[p,p],[{...p,PatientID:1}],[{...p,DischargeDate:"2026-02-30"}]])assert.throws(()=>updateDischarges(csv,{signer:"x",patients}));
});

test("explicit blank cancels active discharge once and permits rescheduling",()=>{
 const input={signer:"x",patients:[p]}, blank={signer:"x",patients:[{...p,DischargeDate:""}]};
 assert.equal(updateDischarges(csv,blank).append,"");
 const next=csv+updateDischarges(csv,input).append;
 const cancel=updateDischarges(next,blank);
 assert.equal(cancel.result.appended,1);
 const history=next+cancel.append;
 const latest=queryDischarges(history,input).patients[0].record;
 assert.equal(latest.Cancelled,"1");assert.equal(latest.DischargeDate,"");
 assert.equal(updateDischarges(history,blank).append,"");
 assert.equal(updateDischarges(history,input).result.patients[0].record.Cancelled,"");
 assert.throws(()=>updateDischarges(csv,{signer:"x",patients:[{PatientID:p.PatientID,AdmissionDate:p.AdmissionDate}]}));
});
