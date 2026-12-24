import { useEffect, useState } from 'react';
import { ArrowRight, LoaderCircle, Sparkles } from 'lucide-react';
import { Button } from '@cnma/react-ui';
import { eightDService, parseList, type Report8D, type Discipline8D } from '@/services/eightd-service';

type Sample = { file: string; symptom: string; workCenter: string; material: string };

export function OpenAIDemo({ onScheduled, busy }: { onScheduled: (id: string) => void; busy: boolean }) {
    const [samples, setSamples] = useState<Sample[]>([]);
    const [index, setIndex] = useState(0);
    const [pending, setPending] = useState(false);
    const [error, setError] = useState('');
    const sample = samples[index];

    useEffect(() => {
        fetch('samples/index.json').then(r => r.json()).then(setSamples)
            .catch(() => setError('Không tải được dữ liệu mẫu. Hãy tải lại trang.'));
    }, []);

    async function analyze() {
        setPending(true);
        setError('');
        try {
            const response = await fetch('samples/' + sample.file);
            if (!response.ok) throw new Error('Sample unavailable');
            const report = await eightDService.analyzeFromJson(await response.text());
            onScheduled(report);
        } catch {
            setError('Chưa tạo được báo cáo. Kiểm tra kết nối và danh sách báo cáo trước khi thử lại.');
        } finally {
            setPending(false);
        }
    }

    return (
        <section className="rounded-xl border border-primary/20 bg-primary/5 p-4 space-y-3" aria-label="OpenAI demo">
            <div className="flex flex-wrap items-center gap-2 text-sm">
                <Sparkles className="size-4 text-primary" />
                <strong>Phân tích 8D với OpenAI</strong>
                <span className="rounded-md border bg-background px-2 py-0.5 font-mono text-xs">{import.meta.env.VITE_OPENAI_DEMO_MODEL}</span>
            </div>
            <div className="flex flex-wrap items-center gap-3">
                <select aria-label="Chọn sự cố mẫu" disabled={pending || !sample}
                    className="h-9 min-w-0 flex-1 basis-72 rounded-lg border bg-background px-3 text-sm"
                    value={index} onChange={e => setIndex(Number(e.target.value))}>
                    {samples.map((s, i) => <option value={i} key={s.file}>{s.symptom}</option>)}
                </select>
                <Button size="sm" onClick={analyze} disabled={pending || busy || !sample}>
                    {pending || busy ? <LoaderCircle className="size-4 animate-spin" /> : <ArrowRight className="size-4" />}
                    {pending || busy ? 'Đang phân tích…' : 'Phân tích D1–D8'}
                </Button>
            </div>
            <p className="text-xs text-muted-foreground">
                {sample && <span className="mr-2 font-mono">{sample.material} · {sample.workCenter}</span>}
                Mỗi lần chạy gửi thông tin sự cố mẫu tới OpenAI và tính phí API. Bản nháp cần được kỹ sư kiểm tra trước khi duyệt.
            </p>
            {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
        </section>
    );
}

const labels: Record<string, string> = {
    D1: 'Thành lập nhóm', D2: 'Mô tả sự cố', D3: 'Khoanh vùng', D4: 'Nguyên nhân gốc',
    D5: 'Khắc phục', D6: 'Xác minh hiệu quả', D7: 'Ngăn tái diễn', D8: 'Đóng hồ sơ',
};

export function OpenAIDraft({ report, steps }: { report: Report8D; steps: Discipline8D[] }) {
    return (
        <section className="space-y-4" aria-label="Bản nháp OpenAI">
            <div className="rounded-xl border border-primary/20 bg-primary/5 p-4 space-y-2">
                <div className="flex flex-wrap items-center gap-3 text-xs text-muted-foreground">
                    <strong className="text-sm text-foreground">OpenAI · {report.aiModelAnalyze}</strong>
                    {report.durationMs != null && <span>{(report.durationMs / 1000).toFixed(1)} giây</span>}
                    {report.tokensUsed != null && <span>{report.tokensUsed.toLocaleString('vi-VN')} token</span>}
                </div>
                <p className="text-sm leading-relaxed">{report.internalSummary}</p>
                <p className="text-xs text-muted-foreground">Đề xuất chờ kỹ sư xác minh. Mở 8D Disciplines để xử lý từng bước.</p>
            </div>
            <div className="grid gap-4 lg:grid-cols-2">
                {steps.map(step => (
                    <article key={step.code} className="min-w-0 rounded-xl border bg-card p-4 space-y-2 break-words">
                        <h3 className="flex items-center gap-2 font-semibold">
                            <span className="rounded-md bg-primary/10 px-2 py-1 text-xs text-primary">{step.code}</span>
                            {labels[step.code]}
                        </h3>
                        <p className="text-sm font-medium">{step.summary}</p>
                        <p className="whitespace-pre-line text-sm leading-relaxed text-muted-foreground">{step.content}</p>
                        {parseList(step.actionItems).map((item, i) => (
                            <p className="border-l-2 border-primary/50 pl-3 text-sm" key={i}>{item}</p>
                        ))}
                    </article>
                ))}
            </div>
        </section>
    );
}
