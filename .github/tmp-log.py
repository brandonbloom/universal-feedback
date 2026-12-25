p='apps/ios/App/MessageEditor.swift'; s=open(p).read()
a='                view.text = text\n'; assert a in s
s=s.replace(a,'            NSLog("OVERWRITE view=[%@] model=[%@]", String(view.text.suffix(12)), String(text.suffix(12)))\n'+a)
open(p,'w').write(s)
