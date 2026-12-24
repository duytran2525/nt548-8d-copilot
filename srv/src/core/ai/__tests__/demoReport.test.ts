import { readFileSync } from 'node:fs';
import { analyze } from '../../../domain/eightd/eightDAnalyzer';
import { DISCIPLINE_CODES, type DisciplineDraft } from '../../../domain/eightd/types';
import { createMockChatProvider } from '../providerFactory';

// Exercise the progressive analyzer and its real post-processing without a DB or network.
jest.mock('../globalModelConfig', () => ({ getGlobalModelConfig: async () => ({}) }));
jest.mock('../../../domain/eightd/graph/engine', () => ({
    findPrecedents: async () =>
        jest.requireActual('../../../domain/eightd/precedent/findPrecedents').emptyPerStepPrecedents(),
}));
jest.mock('../../../domain/eightd/precedent/configRepository', () => ({
    getDisciplineGuide: async () => ({}),
    getStepPromptRuntimeConfig: async (code: string) =>
        jest.requireActual('../../../domain/eightd/precedent/defaults').DEFAULT_STEP_PROMPTS
            .find((step: { stepCode: string }) => step.stepCode === code),
}));

const previous = process.env.MOCK_LLM;
afterEach(() => {
    if (previous === undefined) delete process.env.MOCK_LLM;
    else process.env.MOCK_LLM = previous;
});

test('the NT548 demo emits eight distinct synthetic steps through the analyzer callback', async () => {
    process.env.MOCK_LLM = 'true';
    // The action assigns notificationId before invoking analyze().
    const sample = readFileSync('test-case-valid-sample.json', 'utf8');
    const emitted: DisciplineDraft[] = [];
    const { result, models } = await analyze(sample, async ({ discipline }) => {
        emitted.push(discipline);
    });
    expect(models).toEqual({ parse: 'mock-llm', analyze: 'mock-llm' });
    expect(emitted.map(d => d.code).sort()).toEqual(DISCIPLINE_CODES);
    expect(result.disciplines.map(d => d.code)).toEqual(DISCIPLINE_CODES);
    for (const d of emitted) {
        expect(d.sequence).toBe(Number(d.code[1]));
        expect(d.summary).toMatch(new RegExp('^NT548 demo ' + d.code));
        expect(d.content.trim().length).toBeGreaterThan(20);
        expect(d.dataBacked).toBe(false);
    }
    expect(new Set(emitted.map(d => d.content)).size).toBe(8);
});

test('generic mock chat keeps its fallback response for unrelated requests', async () => {
    process.env.MOCK_LLM = 'true';
    const response = await createMockChatProvider().complete([{ role: 'user', content: 'D1' }], {});
    expect(JSON.parse(response.content)).toEqual({ mock: true, messageCount: 1 });
});
