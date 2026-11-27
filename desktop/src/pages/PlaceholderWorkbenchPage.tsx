import { useNavigation } from '../state/navigation';
import { useWorkspace } from '../state/workspace';
import {
  KeySetupPrompt,
  LineArtEmptyState,
  SketchCard,
  type LineArtKind,
} from '../components/sketchbook';

export type PlaceholderTab = 'schedule' | 'review' | 'benchmarks';

const WORKBENCH_META: Record<
  PlaceholderTab,
  {
    pageTitle: string;
    art: LineArtKind;
    emptyTitle: string;
    emptySubtitle: string;
    showAiPrompt: boolean;
  }
> = {
  schedule: {
    pageTitle: '发布排期',
    art: 'day',
    emptyTitle: '排期工作台将在 M3 阶段完整上线',
    emptySubtitle: '预留月历视图 CRUD、跨平台发布计划以及 ±1 天作品自动对账能力。',
    showAiPrompt: false,
  },
  review: {
    pageTitle: '作品复盘',
    art: 'review',
    emptyTitle: '作品复盘工作台将在 M3 阶段完整上线',
    emptySubtitle:
      '预留中位数对比条、同龄作品增长曲线、inchwise-media:// Range 本地播放、评论词频与 AI 洞察。',
    showAiPrompt: true,
  },
  benchmarks: {
    pageTitle: '对标拆解',
    art: 'works',
    emptyTitle: '对标博主与拉片工作台将在 M3 阶段完整上线',
    emptySubtitle:
      '预留链接解析与无水印下载、倍速/时间码笔记、ffmpeg 音频转写及 5 模块 AI 结构拆解。',
    showAiPrompt: true,
  },
};

export function PlaceholderWorkbenchPage({ tab }: { tab: PlaceholderTab }) {
  const { navigateTo } = useNavigation();
  const { snapshot } = useWorkspace();
  const meta = WORKBENCH_META[tab];
  const aiConfigured = Boolean(snapshot?.credentialsStatus.ai.configured);

  return (
    <section
      aria-labelledby={`placeholder-title-${tab}`}
      style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}
      data-testid={`placeholder-page-${tab}`}
    >
      <header className="sketch-page-header">
        <div>
          <h1 id={`placeholder-title-${tab}`} className="sketch-page-title">
            {meta.pageTitle}
          </h1>
          <p className="sketch-page-subtitle">M3 预留工作台路由占位</p>
        </div>
      </header>

      {meta.showAiPrompt && !aiConfigured ? (
        <KeySetupPrompt kind="ai" variant="banner" testId="goto-configure-ai-key" />
      ) : null}

      <SketchCard variant="raised">
        <LineArtEmptyState
          art={meta.art}
          title={meta.emptyTitle}
          subtitle={meta.emptySubtitle}
          action={{
            label: '回到今天总览',
            onClick: () => navigateTo({ tab: 'today' }),
          }}
        />
      </SketchCard>
    </section>
  );
}
