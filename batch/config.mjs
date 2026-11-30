import {readFile} from "node:fs/promises";
import {resolve,dirname} from "node:path";
import {fileURLToPath} from "node:url";
function ini(text){const sections=new Map();let section;for(const raw of text.replace(/^\uFEFF/,"").split(/\r?\n/)){const line=raw.trim();if(!line||/^[;#]/.test(line))continue;if(/^\[.*\]$/.test(line)){section=new Map();sections.set(line.slice(1,-1).toLowerCase(),section);continue;}const i=line.indexOf("=");if(i>0&&section)section.set(line.slice(0,i).trim().toLowerCase(),line.slice(i+1).trim().replace(/^"(.*)"$/,"$1"));}return sections;}
export async function recordsPath(server= fileURLToPath(new URL("../server/",import.meta.url))){
 const profile=ini(await readFile(resolve(server,"profile.ini"),"utf8")).get("profile")?.get("active")?.toLowerCase();
 if(!profile||!/^[a-z0-9_-]+$/.test(profile))throw Error("Invalid active profile");
 const path=ini(await readFile(resolve(server,"config.ini"),"utf8")).get("data."+profile)?.get("dischargerecordsfile");
 if(!path)throw Error("Missing DischargeRecordsFile");
 return resolve(server,path);
}
