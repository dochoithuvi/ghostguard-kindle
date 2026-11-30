local plugin,root=arg[1],arg[2]
package.loaded['ui/uimanager']={}; package.loaded['ui/widget/infomessage']={}; package.loaded['ui/widget/confirmbox']={}; package.loaded['libs/libkoreader-lfs']=require('lfs')
local M=dofile(plugin..'/smart_update.lua')
assert(M.buildReport(root,root..'/koreader','KindleBasic4','DCPRO_Report_20261130_090000_000.zip'))
local lfs=require('lfs'); local n=0
for f in lfs.dir(root..'/documents/DCPRO_Reports') do if f:match('^DCPRO_Report_') then n=n+1 end end
assert(n==10)
assert(lfs.attributes(root..'/documents/DCPRO_Reports/personal.zip'))
assert(not pcall(M.buildReport,root,root..'/koreader','KindleBasic4','../bad.zip'))
assert(not pcall(M.buildReport,root,root..'/koreader','KindleBasic4','DCPRO_Report_20261130_090000_000.zip'))
print('PASS: report generation, retention, collision and invalid name refusal')
