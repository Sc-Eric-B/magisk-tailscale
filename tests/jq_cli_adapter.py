"""Test-only jq CLI adapter backed by the real libjq Python binding."""
import json
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / '.test-deps'))
import jq

args = iter(sys.argv[1:])
variables = {}
program = None
input_file = None
raw = compact = null = sort = exit_status = raw_input = False
try:
    for arg in args:
        if arg == '--slurpfile':
            name, path = next(args), next(args)
            variables[name] = [json.loads(Path(path).read_text())]
        elif arg == '--arg':
            name, value = next(args), next(args); variables[name] = value
        elif arg == '-f':
            program = Path(next(args)).read_text()
        elif arg.startswith('-'):
            null |= 'n' in arg; raw |= 'r' in arg; compact |= 'c' in arg
            sort |= 'S' in arg; exit_status |= 'e' in arg
            raw_input |= 'R' in arg
        elif program is None:
            program = arg
        else:
            input_file = arg
    value = None if null else (Path(input_file).read_text() if raw_input
                              else json.loads(Path(input_file).read_text()))
    values = jq.compile(program, args=variables).input_value(value).all()
    for item in values:
        if raw and isinstance(item, str): print(item)
        else: print(json.dumps(item, sort_keys=sort,
                              separators=(',', ':') if compact else None))
    if exit_status and (not values or values[-1] is False or values[-1] is None):
        sys.exit(1)
except Exception as error:
    print(type(error).__name__, file=sys.stderr)
    sys.exit(5)
