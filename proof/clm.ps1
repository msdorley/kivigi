$ExecutionContext.SessionState.LanguageMode='ConstrainedLanguage'
"mode $($ExecutionContext.SessionState.LanguageMode)"
try{ Add-Type -AssemblyName PresentationFramework -ErrorAction Stop; 'add-type ok'}catch{"add-type: $_"}
try{ $null=[Windows.Markup.XamlReader]::Parse('<Grid/>'); 'parse ok'}catch{"parse: $_"}
