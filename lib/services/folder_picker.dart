import 'dart:io';

import 'settings_store.dart';

/// 选择结果：区分「用户取消」与「调用失败」，界面据此决定是否提示。
class PickerResult {
  const PickerResult.picked(this.path) : cancelled = false, error = null;

  const PickerResult.cancelled() : path = null, cancelled = true, error = null;

  const PickerResult.failed(this.error) : path = null, cancelled = false;

  final String? path;
  final bool cancelled;
  final String? error;

  bool get ok => path != null;
}

/// Windows 原生文件夹 / 文件选择器。
///
/// 用 PowerShell 调用 `IFileOpenDialog` (Vista 之后的现代对话框)，
/// 因此不需要任何 Flutter 插件；首次调用会把互操作代码编译成 DLL 缓存下来。
class FolderPicker {
  const FolderPicker._();

  /// 缓存的互操作程序集文件名。
  static const String _assemblyName = 'folder_picker.dll';

  /// 内嵌的 PowerShell 脚本，纯 ASCII：中文标题与过滤器通过环境变量传入，
  /// 选中的路径通过 UTF-8 结果文件回传，绕开控制台代码页问题。
  static const String _script = r'''
$ErrorActionPreference = 'Stop'

$cs = @'
using System;
using System.Runtime.InteropServices;

namespace LmcPicker
{
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IFileDialog
    {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
        void AddPlace(IShellItem psi, int fdap);
        void SetDefaultExtension([MarshalAs(UnmanagedType.LPWStr)] string pszDefaultExtension);
        void Close(int hr);
        void SetClientGuid(ref Guid guid);
        void ClearClientData();
        void SetFilter(IntPtr pFilter);
    }

    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IShellItem
    {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }

    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
    public class FileOpenDialogRCW { }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct FilterSpec
    {
        [MarshalAs(UnmanagedType.LPWStr)] public string Name;
        [MarshalAs(UnmanagedType.LPWStr)] public string Spec;
    }

    public static class Picker
    {
        private const uint FOS_PICKFOLDERS = 0x00000020;
        private const uint FOS_FORCEFILESYSTEM = 0x00000040;
        private const uint FOS_PATHMUSTEXIST = 0x00000800;
        private const uint FOS_FILEMUSTEXIST = 0x00001000;
        private const uint SIGDN_FILESYSPATH = 0x80058000;

        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(
            [MarshalAs(UnmanagedType.LPWStr)] string pszPath, IntPtr pbc,
            [MarshalAs(UnmanagedType.LPStruct)] Guid riid,
            [MarshalAs(UnmanagedType.Interface)] out IShellItem ppv);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        public static string Pick(bool folders, string title, string initial,
                                  string filterName, string filterSpec, string defaultName)
        {
            IFileDialog dialog = (IFileDialog)new FileOpenDialogRCW();
            uint options = FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
            if (folders) { options |= FOS_PICKFOLDERS; } else { options |= FOS_FILEMUSTEXIST; }
            dialog.SetOptions(options);

            if (!string.IsNullOrEmpty(title)) { dialog.SetTitle(title); }

            if (!string.IsNullOrEmpty(initial))
            {
                try
                {
                    IShellItem start;
                    SHCreateItemFromParsingName(initial, IntPtr.Zero, typeof(IShellItem).GUID, out start);
                    dialog.SetFolder(start);
                    if (!folders && !string.IsNullOrEmpty(defaultName)) { dialog.SetFileName(defaultName); }
                }
                catch { }
            }

            IntPtr filterPtr = IntPtr.Zero;
            try
            {
                if (!folders && !string.IsNullOrEmpty(filterSpec))
                {
                    FilterSpec spec = new FilterSpec();
                    spec.Name = string.IsNullOrEmpty(filterName) ? "Files" : filterName;
                    spec.Spec = filterSpec;
                    filterPtr = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(FilterSpec)));
                    Marshal.StructureToPtr(spec, filterPtr, false);
                    dialog.SetFileTypes(1, filterPtr);
                    dialog.SetFileTypeIndex(1);
                }

                IntPtr owner = GetForegroundWindow();
                if (dialog.Show(owner) != 0) { return null; }

                IShellItem result;
                dialog.GetResult(out result);
                string path;
                result.GetDisplayName(SIGDN_FILESYSPATH, out path);
                return path;
            }
            finally
            {
                if (filterPtr != IntPtr.Zero) { Marshal.FreeHGlobal(filterPtr); }
            }
        }
    }
}
'@

$dll = $env:LMC_PICKER_DLL
$loaded = $false
if (-not [string]::IsNullOrEmpty($dll)) {
    if (Test-Path -LiteralPath $dll) {
        try { Add-Type -Path $dll; $loaded = $true } catch { $loaded = $false }
    }
    if (-not $loaded) {
        $dllDir = Split-Path -Path $dll -Parent
        if (-not [string]::IsNullOrEmpty($dllDir)) {
            $null = New-Item -ItemType Directory -Path $dllDir -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $dll -Force -ErrorAction SilentlyContinue
        Add-Type -TypeDefinition $cs -Language CSharp -OutputAssembly $dll
        Add-Type -Path $dll
    }
} else {
    Add-Type -TypeDefinition $cs -Language CSharp
}

$folders = ($env:LMC_PICK_MODE -ne 'file')
$picked = [LmcPicker.Picker]::Pick(
    $folders,
    $env:LMC_PICK_TITLE,
    $env:LMC_PICK_INITIAL,
    $env:LMC_PICK_FILTER_NAME,
    $env:LMC_PICK_FILTER_SPEC,
    $env:LMC_PICK_DEFAULT_NAME)

if (-not [string]::IsNullOrEmpty($picked)) {
    $resultFile = $env:LMC_PICK_RESULT
    [System.IO.File]::WriteAllText($resultFile, $picked, (New-Object System.Text.UTF8Encoding($false)))
}
exit 0
''';

  /// 弹出文件夹选择器。
  static Future<PickerResult> pickFolder({
    String title = '选择文件夹',
    String? initialDirectory,
  }) {
    return _invoke(
      mode: 'folder',
      title: title,
      initial: initialDirectory,
      filterName: '',
      filterSpec: '',
      defaultName: '',
    );
  }

  /// 弹出文件选择器。[filterSpec] 用 Windows 过滤器语法，如 `*.exe`。
  static Future<PickerResult> pickFile({
    String title = '选择文件',
    String? initialDirectory,
    String filterName = '文件',
    String filterSpec = '*.*',
    String defaultName = '',
  }) {
    return _invoke(
      mode: 'file',
      title: title,
      initial: initialDirectory,
      filterName: filterName,
      filterSpec: filterSpec,
      defaultName: defaultName,
    );
  }

  static Future<PickerResult> _invoke({
    required String mode,
    required String title,
    required String? initial,
    required String filterName,
    required String filterSpec,
    required String defaultName,
  }) async {
    if (!Platform.isWindows) {
      return const PickerResult.failed('当前平台不支持原生选择器');
    }

    final Directory configDir = SettingsStore().resolveDirectory();
    final Directory binDir = Directory(
      '${configDir.path}${Platform.pathSeparator}bin',
    );
    final String scriptPath =
        '${binDir.path}${Platform.pathSeparator}picker.ps1';
    final String dllPath =
        '${binDir.path}${Platform.pathSeparator}$_assemblyName';
    final String resultPath =
        '${binDir.path}${Platform.pathSeparator}picker.result.txt';

    try {
      await binDir.create(recursive: true);
      await File(scriptPath).writeAsString(_script, flush: true);
      final File resultFile = File(resultPath);
      if (await resultFile.exists()) {
        await resultFile.delete();
      }
    } on FileSystemException catch (error) {
      return PickerResult.failed('无法准备选择器脚本：${error.message}');
    }

    final Map<String, String> environment = <String, String>{
      'LMC_PICK_MODE': mode,
      'LMC_PICK_TITLE': title,
      'LMC_PICK_INITIAL': initial ?? '',
      'LMC_PICK_FILTER_NAME': filterName,
      'LMC_PICK_FILTER_SPEC': filterSpec,
      'LMC_PICK_DEFAULT_NAME': defaultName,
      'LMC_PICK_RESULT': resultPath,
      'LMC_PICKER_DLL': dllPath,
    };

    try {
      final ProcessResult process = await Process.run(
        'powershell.exe',
        <String>[
          '-NoProfile',
          '-STA',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          scriptPath,
        ],
        environment: environment,
        runInShell: false,
        stdoutEncoding: const SystemEncoding(),
        stderrEncoding: const SystemEncoding(),
      );

      final File resultFile = File(resultPath);
      if (await resultFile.exists()) {
        final String picked = (await resultFile.readAsString()).trim();
        if (picked.isNotEmpty) {
          return PickerResult.picked(picked);
        }
      }

      if (process.exitCode != 0) {
        final String detail = ((process.stderr as String?) ?? '').trim();
        return PickerResult.failed(
          detail.isEmpty ? '选择器退出码 ${process.exitCode}' : detail,
        );
      }
      return const PickerResult.cancelled();
    } on ProcessException catch (error) {
      return PickerResult.failed('无法启动 powershell.exe：${error.message}');
    } on Object catch (error) {
      return PickerResult.failed('选择器调用失败：$error');
    }
  }
}
