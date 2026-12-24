export interface AssemblyPart {
  name: string;
  source: string;
}

export interface Manifest {
  title: string;
  productId: string;
  runtimeType: string;
  version: string;
  author: string;
  publisher: string;
  description: string;
  iconPath: string;
  entryPointAssembly: string;
  entryPointType: string;
  hasWmaManifest: boolean;
  hasAppManifest: boolean;
  assemblyParts: AssemblyPart[];
}

export interface ParseResult {
  ok: boolean;
  code?: string;
  error: string;
  entryCount: number;
  manifest: Manifest;
}

export interface InstallResult {
  ok: boolean;
  code?: string;
  error?: string;
  extracted?: number;
  skipped?: number;
  wmaCount?: number;
  manifest?: Manifest;
}

export interface RuntimeReport {
  ready: boolean;
  jitAvailable: boolean;
  libs: Record<string, boolean>;
  assemblies: Record<string, boolean>;
  missing: string[];
}

export interface LaunchResult {
  ok: boolean;
  code: string;
  message?: string;
  exitCode?: number;
  runtime?: RuntimeReport;
}

export function parseXap(path: string): string;
export function installXap(xapPath: string, destDir: string): string;
export function startInstall(xapPath: string, destDir: string): string;
export function cancelInstall(): string;
export function getInstallState(): string;
export function scanWma(rootDir: string): string;
export function checkRuntime(runtimeDir: string): string;
export function launchApp(installDir: string, entryPoint: string, runtimeDir: string): string;
export function startWmaConvert(installDir: string, progressPath: string): string;
export function cancelWmaConvert(): string;
export function getWmaConvertState(): string;
export function countPendingWma(installDir: string): string;
export function sessionMetrics(): string;
