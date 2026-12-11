// Narrow guard for stopping new form generation, not general intent inference.
// An existing draft is outside the scope of this decision.
export function explicitHearingFormWithdrawal(text) {
 const spoken=text.trim().replace(/(?<=\p{Script=Han})\s+(?=\p{Script=Han})/gu,'').replace(/[。！!，,；;、]+$/u,'').trim();
 if (/["'「」『』“”‘’《》?？]/u.test(spoken)) return false;
 const direct=/^(?:不用了|别生成(?:表单|表格)|不要生成(?:表单|表格))$/u;
 if (direct.test(spoken)) return true;
 // Unpunctuated ASR may join the initial request and a final correction.
 // “表带” was observed from Vosk for “表单”; require both withdrawal
 // cues and a direct form request before applying this one bounded alias.
 const request=/^(?:请)?(?:给我|帮我(?:生成|做|建)|我要)(?:一个|一张|个)?(?:临时)?(?:表单|表格)/u;
 if (!request.test(spoken)) return false;
 const terminal=/(?:^|[。！!，,；;、\s])(?:不用了|别生成(?:表单|表格)|不要生成(?:表单|表格))$/u;
 const paired=/不用了[。！!，,；;、\s]*(?:别|不要)生成(?:表单|表格|表带)$/u;
 return terminal.test(spoken)||paired.test(spoken);
}
