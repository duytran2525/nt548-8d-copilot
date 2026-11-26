import argparse
import json
import re
import subprocess
import time


def kubectl(command, *args, timeout=15):
    return subprocess.run([*command, *args], encoding='utf-8', errors='replace', capture_output=True, timeout=timeout)


def main():
    parser = argparse.ArgumentParser(description='Check the GitOps revision before running the smoke test')
    parser.add_argument('revision')
    parser.add_argument('--local', action='store_true', help='Use kubectl in the current local context')
    parser.add_argument('--report-id')
    parser.add_argument('--timeout', default=300, type=int)
    args = parser.parse_args()
    if not re.fullmatch(r'[0-9a-f]{40}', args.revision):
        parser.error('Expected a full Git commit SHA')
    if args.report_id and not re.fullmatch(r'[0-9a-fA-F-]{36}', args.report_id):
        parser.error('Expected a report UUID')

    command = ['kubectl'] if args.local else ['/usr/local/bin/k3s', 'kubectl']
    app = ['-n', 'argocd', 'application', 'eightd']
    refreshed = kubectl(command, 'annotate', *app, 'argocd.argoproj.io/refresh=normal', '--overwrite')
    if refreshed.returncode:
        print(refreshed.stderr.strip())
        return 1
    deadline = time.monotonic() + args.timeout
    last = {}
    while time.monotonic() < deadline:
        response = kubectl(command, 'get', *app, '-o', 'json')
        if response.returncode == 0:
            status = json.loads(response.stdout).get('status', {})
            sync = status.get('sync', {})
            last = {
                'revision': sync.get('revision'),
                'sync': sync.get('status'),
                'health': status.get('health', {}).get('status'),
            }
            if last == {'revision': args.revision, 'sync': 'Synced', 'health': 'Healthy'}:
                print(json.dumps(last), flush=True)
                for name in ('backend', 'frontend', 'model'):
                    remaining = min(45, int(deadline - time.monotonic()))
                    if remaining < 1:
                        print('Timed out waiting for deployment rollout')
                        return 1
                    rolled = kubectl(
                        command, '-n', 'eightd-demo', 'rollout', 'status', 'deployment/' + name,
                        '--timeout=' + str(remaining) + 's', timeout=remaining + 3,
                    )
                    if rolled.returncode:
                        print(rolled.stderr.strip())
                        return rolled.returncode
                args_env = ['EIGHTD_SMOKE_URL=http://frontend:8080']
                if args.report_id:
                    args_env.append('EIGHTD_SMOKE_REPORT_ID=' + args.report_id)
                smoke = kubectl(
                    command, '-n', 'eightd-demo', 'exec', 'deployment/backend', '-c', 'backend',
                    '--', 'env', *args_env, 'node', '/app/ops/scripts/smoke.mjs',
                    timeout=30,
                )
                print(smoke.stdout.strip())
                if smoke.returncode:
                    print(smoke.stderr.strip())
                return smoke.returncode
        time.sleep(5)
    print('Timed out before the expected revision became healthy:', json.dumps(last))
    return 1


if __name__ == '__main__':
    raise SystemExit(main())
