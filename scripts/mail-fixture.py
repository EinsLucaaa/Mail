#!/usr/bin/env python3
"""Local, test-only IMAP/SMTP TLS servers. Never used by the production app."""
import email, base64, json, os, re, socketserver, ssl, subprocess, tempfile, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
root = tempfile.TemporaryDirectory(prefix='mail-protocol-fixture-')
cert, key = os.path.join(root.name, 'cert.pem'), os.path.join(root.name, 'key.pem')
subprocess.run(['openssl','req','-x509','-newkey','rsa:2048','-nodes','-keyout',key,'-out',cert,'-days','1','-subj','/CN=localhost'], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); context.minimum_version = ssl.TLSVersion.TLSv1_2; context.load_cert_chain(cert,key)
state = {'accepted':0,'rejected':0,'commands':[], 'folders':{'INBOX':{7:set()},'Archive':{},'Trash':{}},'payloads':[], 'sentIDs':{}}
plain = b'Hello from the TLS fixture.\r\n'
html = b'<p>Hello <strong>from the TLS fixture.</strong></p>'
attachment = base64.b64encode(b'%PDF-1.4 fixture attachment')
bodystructure = '(("TEXT" "PLAIN" ("CHARSET" "UTF-8") NIL NIL "8BIT" %d 1 NIL NIL NIL)("TEXT" "HTML" ("CHARSET" "UTF-8") NIL NIL "8BIT" %d 1 NIL NIL NIL)("APPLICATION" "PDF" ("NAME" "report.pdf") NIL NIL "BASE64" %d NIL ("ATTACHMENT" ("FILENAME" "report.pdf")) NIL) "MIXED" ("BOUNDARY" "test-boundary") NIL NIL)' % (len(plain), len(html), len(attachment))
envelope = '("Sat, 10 Oct 2026 12:00:00 +0000" "Fixture subject" (("Sender" NIL "sender" "example.com")) (("Sender" NIL "sender" "example.com")) NIL (("Test" NIL "test" "example.com")) NIL NIL NIL "<fixture@example.com>")'
class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True
    def __init__(self, handler, implicit): self.implicit=implicit; super().__init__(('127.0.0.1',0),handler)
    def get_request(self):
        connection,address=super().get_request()
        return (context.wrap_socket(connection,server_side=True) if self.implicit else connection),address
class Handler(socketserver.StreamRequestHandler):
    def send(self,value): self.wfile.write(value.encode() if isinstance(value,str) else value); self.wfile.flush()
    def tls(self):
        self.connection=context.wrap_socket(self.connection,server_side=True)
        self.rfile=self.connection.makefile('rb'); self.wfile=self.connection.makefile('wb')
class IMAP(Handler):
    def handle(self):
        self.send('* OK local IMAP test server ready\r\n'); folder='INBOX'
        while True:
            raw=self.rfile.readline()
            if not raw: break
            line=raw.decode().strip(); tag,_,command=line.partition(' '); upper=command.upper()
            # Authentication commands are deliberately omitted from logs.
            if not upper.startswith(('LOGIN','AUTHENTICATE')): state['commands'].append(command)
            if upper.startswith('CAPABILITY'): self.send('* CAPABILITY IMAP4rev1 UIDPLUS MOVE STARTTLS AUTH=PLAIN\r\n'+tag+' OK CAPABILITY done\r\n')
            elif upper.startswith('STARTTLS'): self.send(tag+' OK begin TLS\r\n'); self.tls()
            elif upper.startswith('LOGIN'): self.send(tag+' OK authenticated\r\n')
            elif upper.startswith('LIST'):
                for name in state['folders']: self.send('* LIST (\\%s) "/" "%s"\r\n' % ('Inbox' if name=='INBOX' else name,name))
                self.send(tag+' OK LIST done\r\n')
            elif upper.startswith(('SELECT','EXAMINE')):
                folder=command.split(' ',1)[1].strip('"')
                self.send('* FLAGS (\\Seen \\Flagged \\Deleted)\r\n* %d EXISTS\r\n* 0 RECENT\r\n* OK [UIDVALIDITY 42] validity\r\n* OK [UIDNEXT 100] next\r\n%s OK [READ-WRITE] SELECT done\r\n' % (len(state['folders'].get(folder,{})),tag))
            elif upper.startswith('UID FETCH'):
                match=re.search(r'UID FETCH (\S+)',command,re.I); wanted=match.group(1)
                def includes(uid):
                    for item in wanted.split(','):
                        if ':' in item:
                            lo,hi=item.split(':');lo=int(lo) if lo!='*' else 100;hi=int(hi) if hi!='*' else 100
                            if min(lo,hi)<=uid<=max(lo,hi): return True
                        elif item==str(uid): return True
                    return False
                for sequence,(uid,flags) in enumerate(list(state['folders'].get(folder,{}).items()),1):
                    if not includes(uid): continue
                    attrs=['UID '+str(uid)]
                    if 'FLAGS' in upper: attrs.append('FLAGS ('+' '.join(sorted(flags))+')')
                    if 'ENVELOPE' in upper: attrs.append('ENVELOPE '+envelope.replace('<fixture@example.com>',state['sentIDs'].get((folder,uid),'<fixture@example.com>')))
                    if 'INTERNALDATE' in upper: attrs.append('INTERNALDATE "10-Oct-2026 12:00:00 +0000"')
                    if 'BODYSTRUCTURE' in upper: attrs.append('BODYSTRUCTURE '+bodystructure)
                    part=re.search(r'BODY(?:\.PEEK)?\[([^\]]*)\]',command,re.I)
                    if part:
                        section=part.group(1); data={'1':plain,'2':html,'3':attachment}.get(section,b'References: <root@example.com>\r\n\r\n' if section.startswith('HEADER') else plain)
                        self.send('* %d FETCH (%s BODY[%s] {%d}\r\n' % (sequence,' '.join(attrs),section,len(data))); self.send(data); self.send(')\r\n')
                    else: self.send('* %d FETCH (%s)\r\n' % (sequence,' '.join(attrs)))
                self.send(tag+' OK FETCH done\r\n')
            elif upper.startswith('UID SEARCH'):
                quoted=re.findall(r'"([^"\\]*(?:\\.[^"\\]*)*)"',command)
                wanted=quoted[-1] if quoted else command.split()[-1]
                found=[str(uid) for uid in state['folders'].get(folder,{}) if state['sentIDs'].get((folder,uid))==wanted]
                self.send('* SEARCH'+(' '+' '.join(found) if found else '')+'\r\n'+tag+' OK SEARCH done\r\n')
            elif upper.startswith('APPEND'):
                match=re.search(r'APPEND "?([^" ]+)"?.*\{(\d+)\}',command,re.I)
                if not match: self.send(tag+' BAD malformed APPEND\r\n'); continue
                target=match.group(1);length=int(match.group(2)); self.send('+ ready\r\n')
                payload=self.rfile.read(length);self.rfile.readline()
                uid=max(state['folders'].get(target,{}) or {0:None})+1
                state['folders'].setdefault(target,{})[uid]={'\\Seen'}
                state['sentIDs'][(target,uid)]=email.message_from_bytes(payload).get('Message-ID','')
                self.send(tag+' OK [APPENDUID 42 %d] APPEND done\r\n'%uid)
            elif upper.startswith('UID STORE'):
                match=re.search(r'UID STORE (\d+) ([+-]?)FLAGS(?:\.SILENT)? \(([^)]*)\)',command,re.I)
                if match:
                    uid=int(match.group(1)); flags=set(match.group(3).split()); old=state['folders'][folder].setdefault(uid,set())
                    if match.group(2)=='+':old.update(flags)
                    elif match.group(2)=='-':old.difference_update(flags)
                    else: state['folders'][folder][uid]=flags
                self.send(tag+' OK STORE done\r\n')
            elif upper.startswith('UID MOVE'):
                match=re.search(r'UID MOVE (\d+) "?([^"\r\n]+)"?',command,re.I)
                uid=int(match.group(1)); destination=match.group(2); flags=state['folders'][folder].pop(uid,set());state['folders'].setdefault(destination,{})[9]=flags
                self.send('* 1 EXPUNGE\r\n'+tag+' OK [COPYUID 42 %d 9] MOVE done\r\n'%uid)
            elif upper.startswith('LOGOUT'): self.send('* BYE goodbye\r\n'+tag+' OK LOGOUT done\r\n');break
            elif upper.startswith(('NOOP','CLOSE','UNSELECT')): self.send(tag+' OK done\r\n')
            else: self.send(tag+' BAD unsupported fixture command\r\n')
class SMTP(Handler):
    def handle(self):
        self.send('220 localhost ESMTP test fixture\r\n'); auth=None; recipients=[]
        while True:
            raw=self.rfile.readline()
            if not raw:break
            line=raw.decode().strip();upper=line.upper()
            if auth:
                if auth=='username':auth='password';self.send('334 UGFzc3dvcmQ6\r\n')
                else:auth=None;self.send('235 2.7.0 authenticated\r\n')
            elif upper.startswith(('EHLO','HELO')):self.send('250-localhost\r\n250-STARTTLS\r\n250-AUTH LOGIN PLAIN\r\n250-8BITMIME\r\n250 SIZE 52428800\r\n')
            elif upper.startswith('STARTTLS'):self.send('220 Ready to start TLS\r\n');self.tls()
            elif upper.startswith('AUTH LOGIN'):auth='password' if len(line.split())>2 else 'username';self.send('334 UGFzc3dvcmQ6\r\n' if auth=='password' else '334 VXNlcm5hbWU6\r\n')
            elif upper.startswith('AUTH PLAIN'):
                if len(line.split())>2:self.send('235 2.7.0 authenticated\r\n')
                else:auth='plain';self.send('334 \r\n')
            elif upper.startswith('MAIL FROM'):recipients=[];self.send('250 2.1.0 sender accepted\r\n')
            elif upper.startswith('RCPT TO'):
                if 'REJECT@' in upper:state['rejected']+=1;self.send('550 5.1.1 Recipient rejected by fixture\r\n')
                else:recipients.append(line);self.send('250 2.1.5 recipient accepted\r\n')
            elif upper=='DATA':
                self.send('354 End data with <CRLF>.<CRLF>\r\n');payload=b''
                while True:
                    part=self.rfile.readline()
                    if part==b'.\r\n' or not part:break
                    payload+=part[1:] if part.startswith(b'..') else part
                if b'REJECT-DATA' in payload:state['rejected']+=1;self.send('554 5.7.1 Message rejected by fixture\r\n')
                elif b'AMBIGUOUS' in payload:state['accepted']+=1;break
                else:state['accepted']+=1;state['payloads'].append(payload.decode(errors='replace'));self.send('250 2.0.0 accepted fixture-id\r\n')
            elif upper=='QUIT':self.send('221 goodbye\r\n');break
            elif upper=='RSET':recipients=[];self.send('250 reset\r\n')
            else:self.send('500 unsupported command\r\n')
class Status(BaseHTTPRequestHandler):
    def do_GET(self):
        value={k:v for k,v in state.items() if k!='folders'}; data=json.dumps(value).encode(); self.send_response(200);self.end_headers();self.wfile.write(data)
    def log_message(self,*args):pass
servers={'imapTLS':Server(IMAP,True),'imapSTARTTLS':Server(IMAP,False),'smtpTLS':Server(SMTP,True),'smtpSTARTTLS':Server(SMTP,False),'status':ThreadingHTTPServer(('127.0.0.1',0),Status)}
for server in servers.values():threading.Thread(target=server.serve_forever,daemon=True).start()
print(json.dumps({key:server.server_address[1] for key,server in servers.items()}),flush=True)
threading.Event().wait()
