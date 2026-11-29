import {encodeCsvRow} from "./csv.js";

// XLSX is a ZIP container. Only the first worksheet is imported.
export async function xlsxToCsv(buffer){
 const v=new DataView(buffer), bytes=new Uint8Array(buffer), decoder=new TextDecoder();
 const u16=p=>v.getUint16(p,true),u32=p=>v.getUint32(p,true);
 let end=bytes.length-22;
 while(end>=Math.max(0,bytes.length-65557)&&u32(end)!==0x06054b50)end--;
 if(end<0||u32(end)!==0x06054b50)throw Error("Invalid XLSX ZIP");
 const entries=new Map();let p=u32(end+16);
 for(let i=0;i<u16(end+10);i++){
  if(u32(p)!==0x02014b50)throw Error("Invalid XLSX directory");
  const n=u16(p+28),name=decoder.decode(bytes.subarray(p+46,p+46+n));
  entries.set(name,{method:u16(p+10),size:u32(p+20),expanded:u32(p+24),offset:u32(p+42),flags:u16(p+8)});
  p+=46+n+u16(p+30)+u16(p+32);
 }
 async function xml(name){
  const e=entries.get(name);if(!e)throw Error("Missing XLSX component: "+name);
  if(e.expanded>32*1024*1024||e.flags&1)throw Error("Unsupported XLSX component");
  const o=e.offset;if(u32(o)!==0x04034b50)throw Error("Invalid XLSX entry");
  const start=o+30+u16(o+26)+u16(o+28);
  let data=bytes.slice(start,start+e.size);
  if(e.method===8){
   const reader=new Blob([data]).stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader();
   const chunks=[];let total=0;
   try{while(true){const {done,value}=await reader.read();if(done)break;total+=value.length;if(total>e.expanded||total>32*1024*1024)throw Error("XLSX expansion limit");chunks.push(value);}}finally{await reader.cancel();}
   data=new Uint8Array(await new Blob(chunks).arrayBuffer());
  }else if(e.method!==0)throw Error("Unsupported XLSX compression");
  if(data.length!==e.expanded)throw Error("Invalid XLSX entry size");
  const doc=new DOMParser().parseFromString(decoder.decode(data),"application/xml");
  if(doc.getElementsByTagName("parsererror").length)throw Error("Invalid XLSX XML");
  return doc;
 }
 const all=(node,tag)=>Array.from(node.getElementsByTagNameNS("*",tag));
 const texts=node=>all(node,"t").map(t=>t.textContent).join("");
 const workbook=await xml("xl/workbook.xml"),sheet=all(workbook,"sheet")[0];
 if(!sheet)throw Error("Empty XLSX workbook");
 const id=sheet.getAttributeNS("http://schemas.openxmlformats.org/officeDocument/2006/relationships","id")||sheet.getAttribute("r:id");
 const rel=all(await xml("xl/_rels/workbook.xml.rels"),"Relationship").find(r=>r.getAttribute("Id")===id);
 if(!rel||rel.getAttribute("TargetMode")==="External")throw Error("Invalid XLSX worksheet");
 const target=rel.getAttribute("Target");
 const path=target.startsWith("/")?target.slice(1):"xl/"+target;
 const shared=entries.has("xl/sharedStrings.xml")?all(await xml("xl/sharedStrings.xml"),"si").map(texts):[];
 const styles=entries.has("xl/styles.xml")?await xml("xl/styles.xml"):null;
 const formats=new Map(styles?all(styles,"numFmt").map(n=>[n.getAttribute("numFmtId"),n.getAttribute("formatCode")]):[]);
 const xfs=styles?all(all(styles,"cellXfs")[0]||styles,"xf"):[];
 const date1904=all(workbook,"workbookPr")[0]?.getAttribute("date1904")==="1";
 const rows=[];let width=0;
 for(const row of all(await xml(path),"row")){
  if(rows.length>=10000)throw Error("XLSX row limit");
  const values=[];
  for(const c of all(row,"c")){
   const letters=/^([A-Z]+)[0-9]+$/.exec(c.getAttribute("r")||"")?.[1];
   if(!letters)throw Error("Invalid XLSX cell reference");
   let col=0;for(const ch of letters)col=col*26+ch.charCodeAt(0)-64;
   if(col>200)throw Error("XLSX column limit");
   let value=all(c,"v")[0]?.textContent??"",type=c.getAttribute("t");
   if(type==="s"){if(shared[Number(value)]===undefined)throw Error("Invalid XLSX shared string");value=shared[Number(value)];}
   else if(type==="inlineStr")value=texts(c);
   else if(type==="e")throw Error("XLSX contains cell error");
   else if((!type||type==="n")&&value!==""){
    const fmt=xfs[Number(c.getAttribute("s")||0)]?.getAttribute("numFmtId")||"0",code=formats.get(fmt)||"";
    if(/^0+$/.test(code))value=value.padStart(code.length,"0");
    else if([14,15,16,17,22].includes(Number(fmt))||/[dy]/i.test(code.replace(/"[^"]*"/g,""))){
     const n=Number(value);if(Number.isFinite(n))value=new Date(Date.UTC(date1904?1904:1899,date1904?0:11,date1904?1:30)+Math.floor(n)*86400000).toISOString().slice(0,10);
    }
   }
   values[col-1]=value;width=Math.max(width,col);
  }
  if(values.some(v=>v!==""))rows.push(values);
 }
 if(!rows.length)throw Error("Empty XLSX worksheet");
 return rows.map(r=>encodeCsvRow(Array.from({length:width},(_,i)=>r[i]??""))).join("");
}
