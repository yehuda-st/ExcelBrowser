import {mkdtemp,mkdir,writeFile,readFile,cp,rm,open} from "node:fs/promises";
import {dirname,join} from "node:path";
import {fileURLToPath} from "node:url";
import {spawnSync} from "node:child_process";
import assert from "node:assert/strict";
import {recordsPath} from "./config.mjs";
import {CSV_RECORD_COLUMNS} from "../docs/src/core/csv-record-schema.js";
import {encodeCsvRow} from "../docs/src/transport/csv.js";
let temp,step="resolve active profile";
try{
 const target=await recordsPath();
 await readFile(target);
 console.log("PASS: active profile and records read");
 step="create isolated test directory";
 temp=await mkdtemp(join(dirname(target),"batch-self-test-"));
 const root=fileURLToPath(new URL("../",import.meta.url));
 await cp(join(root,"batch"),join(temp,"batch"),{recursive:true});
 await cp(join(root,"docs","src"),join(temp,"docs","src"),{recursive:true});
 await mkdir(join(temp,"server"));
 await writeFile(join(temp,"package.json"),'{"type":"module"}');
 await writeFile(join(temp,"server","profile.ini"),"[Profile]\nActive=test\n");
 await writeFile(join(temp,"server","config.ini"),"[Data.test]\nDischargeRecordsFile=records.csv\n");
 const file=join(temp,"server","records.csv"),header=encodeCsvRow(CSV_RECORD_COLUMNS);
 await writeFile(file,header);
 const patient={PatientID:"000000001",AdmissionDate:"2026-11-10",DischargeDate:"2026-12-03",PatientName:"Synthetic Test"};
 const input={signer:"Self test",patients:[patient]};
 function cli(command,data,...args){
  const r=spawnSync(process.execPath,[join(temp,"batch","cli.mjs"),command,...args],{input:JSON.stringify(data),encoding:"utf8",timeout:20000,windowsHide:true});
  assert.equal(r.status,0,r.stderr||r.error?.message);return JSON.parse(r.stdout);
 }
 step="dry run";assert.equal(cli("update",input,"--dry-run").appended,1);assert.equal(await readFile(file,"utf8"),header);console.log("PASS: dry run");
 step="append";assert.equal(cli("update",input).appended,1);const first=await readFile(file,"utf8");assert.ok(first.startsWith(header));console.log("PASS: append");
 step="query";assert.equal(cli("query",input).patients[0].record.PatientID,patient.PatientID);console.log("PASS: query and text ID");
 step="unchanged";assert.equal(cli("update",input).unchanged,1);assert.equal(await readFile(file,"utf8"),first);console.log("PASS: unchanged date");
 step="change date";const changed={...input,patients:[{...patient,DischargeDate:"2026-12-04"}]};assert.equal(cli("update",changed).appended,1);assert.ok((await readFile(file,"utf8")).startsWith(first));assert.equal(cli("query",input).patients[0].record.DischargeDate,"2026-12-04");console.log("PASS: change date and preserve history");
 step="exclusive gate";const gate=await open(file+".batch-lock","wx");try{const r=spawnSync(process.execPath,[join(temp,"batch","cli.mjs"),"update"],{input:JSON.stringify(input),encoding:"utf8",timeout:20000});assert.equal(r.status,1);assert.match(r.stderr,/EEXIST/);}finally{await gate.close();}console.log("PASS: concurrent batch blocked");
 console.log("PASS: all workstation checks; real records unchanged");
}catch(e){console.error("FAIL:",step,e.message);process.exitCode=1;}
finally{if(temp){try{await rm(temp,{recursive:true,force:true});}catch(e){console.error("Cleanup failed:",temp,e.message);process.exitCode=1;}}}
