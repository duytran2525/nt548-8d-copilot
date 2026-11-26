import { useState } from 'react';
import { Button } from '@cnma/react-ui';
import axiosInstance from '@/services/core/axios-instance';

type Suggestion = { defectGroup: string; confidence: number | string; modelVersion: string };
const names: Record<string, string> = {
    surface: 'Surface defect',
    dimensional: 'Dimensional defect',
    assembly: 'Assembly defect',
};

export function DefectGroupSuggestion({ description }: { description: string }) {
    const [pending, setPending] = useState(false);
    const [suggestion, setSuggestion] = useState<Suggestion | null>(null);
    const [error, setError] = useState(false);

    async function suggest() {
        setPending(true);
        setError(false);
        setSuggestion(null);
        try {
            const response = await axiosInstance.post<Suggestion>(
                'api/cnma/EIGHTD_SRV/suggestDefectGroup', { description },
            );
            setSuggestion(response.data);
        } catch {
            setError(true);
        } finally {
            setPending(false);
        }
    }

    return (
        <div className="mt-2 flex flex-wrap items-center gap-2 text-sm">
            <Button type="button" variant="outline" size="sm" disabled={pending} onClick={() => void suggest()}>
                {pending ? 'Checking description…' : 'Suggest defect group'}
            </Button>
            <span role="status">
                {suggestion && (
                    <>
                        {names[suggestion.defectGroup] ?? suggestion.defectGroup}{' · '}
                        {Math.round(Number(suggestion.confidence) * 100)}% model confidence{' · '}
                        Model {suggestion.modelVersion}
                    </>
                )}
                {error && 'Defect group suggestion is unavailable. Try again later.'}
            </span>
        </div>
    );
}
