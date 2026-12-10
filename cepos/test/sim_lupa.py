import sys, os
from lupa import lua54
L = lua54.LuaRuntime()
g = L.globals()
args = sys.argv[2:]
g.arg = L.table_from({i+1: a for i, a in enumerate(args)})
def listdir(p):
    try: return L.table_from(sorted(os.listdir(p)))
    except Exception: return L.table()
g.SIM_LISTDIR = listdir
L.execute(open(sys.argv[1]).read())
