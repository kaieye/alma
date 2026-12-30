import { PromptOptimizeResult } from '../networking/AlmaApi';

/** Ordinary Chat's prompt rewrite state: tap again cancels, one Undo restores
 * the exact draft, and an edited draft cannot be overwritten by a late reply. */
export class PromptOptimizer {
  isOptimizing: boolean = false;
  errorMessage: string = '';
  private generation: number = 0;
  private undoOriginal: string | undefined = undefined;
  private undoOptimized: string | undefined = undefined;

  get canUndo(): boolean {
    return !this.isOptimizing && this.undoOriginal !== undefined;
  }

  syncDraft(currentText: string): void {
    if (this.undoOptimized !== undefined && currentText !== this.undoOptimized) this.clearUndo();
  }

  clearUndo(): void {
    this.undoOriginal = undefined;
    this.undoOptimized = undefined;
  }

  cancel(clearUndo: boolean = false): void {
    if (this.isOptimizing) {
      this.generation += 1;
      this.isOptimizing = false;
    }
    if (clearUndo) this.clearUndo();
  }

  popUndo(): string | undefined {
    const original = this.undoOriginal;
    this.clearUndo();
    return original;
  }

  /** Starts a rewrite or invalidates the in-flight result when tapped again. */
  async toggleOptimize(draft: string,
    run: (prompt: string) => Promise<PromptOptimizeResult>,
    currentText: () => string,
    apply: (text: string) => void): Promise<void> {
    if (this.isOptimizing) {
      this.cancel(false);
      return;
    }
    if (draft.trim().length === 0) return;

    this.generation += 1;
    const generation = this.generation;
    const original = draft;
    this.isOptimizing = true;
    this.errorMessage = '';
    this.clearUndo();
    try {
      const result = await run(original);
      if (generation !== this.generation) return;
      this.isOptimizing = false;
      if (currentText() !== original) return;
      if (result.prompt.trim().length === 0) {
        return;
      }
      this.undoOriginal = original;
      this.undoOptimized = result.prompt;
      apply(result.prompt);
    } catch (e) {
      if (generation !== this.generation) return;
      this.isOptimizing = false;
      const failure = e as Error;
      this.errorMessage = failure.message.trim().length > 0 ? failure.message : 'Failed to optimize prompt';
    }
  }
}
