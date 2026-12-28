# Controllo della sola sintassi Swift, senza un Mac (serve: pip install tree_sitter tree_sitter_swift).
# NON trova nomi o tipi sbagliati: quelli li trova la compilazione su GitHub.
# Uso: cd Sources/EQPec; python3 ../../scripts/controlla_swift.py *.swift | grep -v " 0 "   (niente = ok)
import sys,tree_sitter as t,tree_sitter_swift as s
p=t.Parser(t.Language(s.language()))
for f in sys.argv[1:]:
    b=open(f,'rb').read(); r=p.parse(b).root_node; q=[r]; e=[]
    while q:
        n=q.pop()
        if n.type=='ERROR' or n.is_missing: e.append((n.start_point[0]+1,n.type,b[n.start_byte:n.end_byte][:80]))
        elif n.has_error: q+=n.children
    print(f,len(e),e[:6])
