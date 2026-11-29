import test from "node:test";
import assert from "node:assert/strict";
import {spawnSync} from "node:child_process";
import {readFile} from "node:fs/promises";
const path="server/ci-records.csv";
const patient={PatientID:"000009999",AdmissionDate:"2026-11-10",DischargeDate:"2026-12-03",PatientName:"בדיקה"};
function cli(command,input,...args){const r=spawnSync(process.execPath,["batch/cli.mjs",command,...args],{input:JSON.stringify(input),encoding:"utf8",timeout:60000});assert.equal(r.status,0,r.stderr);return JSON.parse(r.stdout);}
test("batch append under restricted ACL and server visibility",async()=>{
 const before=await readFile(path),input={signer:"בדיקה",patients:[patient]};
 assert.equal(cli("update",input,"--dry-run").appended,1);
 assert.deepEqual(await readFile(path),before);
 assert.equal(cli("update",input).appended,1);
 const after=await readFile(path);assert.deepEqual(after.subarray(0,before.length),before);
 assert.equal(cli("query",input).patients[0].record.PatientID,patient.PatientID);
 assert.equal(cli("update",input).unchanged,1);
 assert.deepEqual(await readFile(path),after);
 const response=await fetch("http://127.0.0.1:8765/api/records",{headers:{"X-Discharge-Client":"1"}});
 assert.equal(response.status,200);assert.ok((await response.text()).includes(patient.PatientID));
});
