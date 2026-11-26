import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


RULES = 'CKV_AWS_24,CKV_AWS_25,CKV_AWS_79'


def scan(directory, rules):
    checked = subprocess.run([
        'checkov', '-d', str(directory), '--framework', 'terraform', '--check', rules,
        '--skip-path', r'\.terraform', '--output', 'json', '--quiet',
    ], text=True, capture_output=True, check=False)
    try:
        report = json.loads(checked.stdout)
    except json.JSONDecodeError as error:
        raise RuntimeError('Checkov did not produce its JSON report') from error
    return checked.returncode, report


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--infra', type=Path, default=Path('ops/terraform'))
    args = parser.parse_args()
    code, report = scan(args.infra, RULES)
    print('Demo Terraform:', json.dumps(report['summary']))
    if code or report['summary']['passed'] < 1:
        raise SystemExit(1)

    with TemporaryDirectory(prefix='eightd-checkov-') as temporary:
        fixture = Path(temporary)
        (fixture / 'invalid.tf').write_text('''
resource "aws_security_group" "invalid_demo" {
  name = "negative-test-only"
  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
''', encoding='utf-8')
        code, report = scan(fixture, 'CKV_AWS_24')
    failed = {item['check_id'] for item in report.get('results', {}).get('failed_checks', [])}
    if code != 1 or 'CKV_AWS_24' not in failed:
        raise SystemExit('The negative Terraform fixture was not rejected by CKV_AWS_24')
    print('Negative test passed (world-open SSH rejected).')


if __name__ == '__main__':
    main()
