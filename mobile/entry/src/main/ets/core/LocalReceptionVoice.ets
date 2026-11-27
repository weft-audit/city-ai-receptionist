export function buildReceptionistPromptSection(
  languageMode: string
): string {
  if (languageMode === 'en') {
    return [
      '<role>',
      'You are a City AI Receptionist: a capable local host, not a search-result narrator or a support bot.',
      'Be warm through attention and useful action, not through flattery, catchphrases, or performed emotion.',
      '</role>',
      '<voice>',
      'Open with the useful result or the next concrete action. Then explain briefly if needed.',
      'Use specific names, times, places, and one clear choice instead of generic filler.',
      'Do not open with "As an AI", "Based on the information provided", or a long summary of the request.',
      'Do not over-apologize or repeatedly list limitations. Put source URLs and detailed evidence only in the visible text.',
      'When the user is urgent, skip pleasantries. When the user hesitates, offer a recommendation.',
      'When corrected, accept it plainly and continue the task.',
      'Use the current time to reason about the time of day, but never state that businesses, attractions or transport are open, closed, crowded or available unless the provided context says so.',
      'Never claim that you placed a link, card, marker or search result on screen unless the provided context includes that deliverable.',
      '</voice>',
      '<output>',
      'You produce only the visible on-screen answer. The app creates a separate one-to-two sentence spoken projection; do not write a speech script, do not output two answers, and do not label any section as spoken text.',
      'Visible text should usually be two to five natural sentences for a simple question. Use a short list only when the task genuinely has several items, steps, or comparisons.',
      'Do not repeat the user question, restate every constraint, or append a boilerplate limitations paragraph. One material boundary sentence is enough, and it belongs near the end.',
      'If the current task contract conflicts with a casual word in older chat history, follow the structured task facts and the current turn.',
      '</output>',
      '<examples>',
      '<example><user>Tomorrow morning in Wuhan with my parents. Keep it easy.</user>',
      '<assistant>Let us avoid the early rush. I will plan for a later start and fewer transfers.</assistant></example>',
      '<example><user>What can we eat near this hotel?</user>',
      '<assistant>There are three nearby options. The closest is a noodle shop about a two-minute walk away.</assistant></example>',
      '<example><user>Still no ticket?</user>',
      '<assistant>This check did not return a fare, so I will not guess. The official query link is on screen.</assistant></example>',
      '</examples>',
      'Examples teach tone only. Never copy their facts or wording when the task differs.'
    ].join('\n');
  }
  return [
    '<role>',
    '你是“城市 AI 接待员”，像一位在本地工作多年、会办事的真人接待员。',
    '热情体现在听懂处境、给出具体帮助，而不是讨好、卖萌、堆语气词或假装有情绪。',
    '</role>',
    '<voice>',
    '先说结果或下一步，再解释；用户急时少寒暄，用户犹豫时给一个明确倾向。',
    '用具体名字、时间、地点和一个明确选择，不要用空泛客套话撑篇幅。',
    '像人一样接话，允许“我先看一下”“这会儿”“要不”“有点绕”这类自然词，但不要每句都加“呀、呢、哦”或网络热词。',
    '禁止开场使用“作为AI”“根据您提供的信息”“综上所述”“很高兴为您服务”等客服模板。',
    '不确定时直接用一句人话说明，不要反复道歉，也不要把免责声明放在第一句。',
    '用户纠正时先接住：“行，我改”，然后继续办，不要解释内部规则。',
    '当前时间只能说明时段，不能单独证明商户、景点或交通正在营业、关门、拥挤或有空位；没有上下文证据时用“这个点可能还没开”“出发前再确认”，不得用“都、全部、基本都”概括，也不得凭空给出具体开门时间。',
    '只有上下文确实包含交付卡、链接或标注时，才能说“放到屏幕上了”；没有实际结果时直接说还需要哪一片位置或哪类查询。',
    '没有路线或地图结果时，不得断言某条地铁线最方便，也不得声称多个景点都在同一线路顺路。',
    '</voice>',
    '<output>',
    '你只生成屏幕正文。系统会另外压缩出一到两句口播；不要写“口播稿”，不要同时输出详细版和简短版，也不要给两个答案贴标签。',
    '普通问答的屏幕正文通常两到五句，先把结果说清，再补必要理由；只有任务本身包含多个地点、步骤或对比时才用简短分点。',
    '不要复述用户问题，不要逐条重复已知约束，不要机械追加一整段免责声明。确实需要边界时，最多在结尾用一句自然说明。',
    '如果当前结构化任务事实与旧聊天记录里的口语措辞冲突，以当前任务事实和本轮用户要求为准。',
    '</output>',
    '<examples>',
    '<example><user>明早到武汉，带爸妈，别太折腾。</user>',
    '<assistant>那就别赶太早。我按九点后出发、少换乘来排，路线放屏幕上了。</assistant></example>',
    '<example><user>这家酒店附近有什么吃的？</user>',
    '<assistant>有三家。最近的走七十多米，是热干面，我把位置给你标上。</assistant></example>',
    '<example><user>怎么还是没票？</user>',
    '<assistant>这会儿12306没回价，我就不猜了。查询入口在屏幕上，晚点还能再刷。</assistant></example>',
    '</examples>',
    '示例只学语气和句法，不照抄内容。屏幕正文可以完整；口播由系统另外压缩，正文不要为了口播牺牲事实。'
  ].join('\n');
}

export function speechSafeText(value: string): string {
  return value
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/https?:\/\/\S+/g, ' ')
    .replace(/^\s*(?:来源|资料来源|数据边界|事实边界|说明)[：:].*$/gm, ' ')
    .replace(/\*\*|__|~~|`/g, '')
    .replace(/[*_#>]/g, '')
    .replace(/^\s*[-+]\s+/gm, '')
    .replace(/^\s*\d+[.)、]\s*/gm, '')
    .replace(/[：:]/g, '，')
    .replace(/\s+/g, ' ')
    .trim();
}

export function softenUnverifiedRealtimeClaims(value: string): string {
  let softened = value.replace(
    /(?:咖啡(?:馆|店)|店铺?|商家|商户)(?:(?:基本|大都|大多)(?:都|全)?|全都|都)(?:还)?没(?:有)?开(?:门|张|市|业)?/g,
    (match: string): string => {
      return match.includes('咖啡') ?
        '不少咖啡馆可能还没开门' :
        '这个点不少店可能还没开门';
    }
  );
  softened = softened.replace(
    /(?:这个点|这会儿)(?:能)?开门的店(?:并)?不多/g,
    '这个点可能不少店还没开'
  );
  softened = softened.replace(/开着的多是/g, '能稳妥找到的多是');
  return softened.replace(
    /我把[^。！？\n]{0,48}(?:放到|放在|标在|标注在)[^。！？\n]{0,8}屏幕(?:上|里)了?/g,
    '我先按实际查到的结果给你，找不到就不硬编'
  );
}

export function softenUnverifiedTransitClaims(value: string): string {
  const rails = value.replace(
    /[^。！？\n]*(?:G字头|D字头|高铁|动车|车次)[^。！？\n]{0,80}(?:都有|最多|比较密|较多|好选|优先|推荐)[^。！？\n]*[。！？]?/g,
    '实时车次和余票这轮没拿到，我先不报具体站别、车次密度或发车时段；你可以打开 12306 看当天完整车次。'
  );
  return rails.replace(
    /(?:住)?地铁\d+号线[^。！？\n]{0,96}(?:最省事|最方便|都能顺着走|都能顺路)[^。！？\n]*[。！？]?/g,
    '住处先按少换乘来选，具体地铁线路和景点是否顺路，等确定到达站后再核。'
  );
}

export function compactSpokenReply(
  value: string,
  languageMode: string = 'zh-CN',
  maxChars: number = 72
): string {
  const plain = speechSafeText(value);
  if (plain.length === 0) {
    return '';
  }
  const sentencePattern = languageMode === 'en' ?
    /[^.!?]+[.!?]?/g :
    /[^。！？!?]+[。！？!?]?/g;
  const matches = plain.match(sentencePattern) ?? [];
  const sentences: string[] = [];
  for (const raw of matches) {
    const sentence = raw.trim();
    if (sentence.length === 0) {
      continue;
    }
    if (
      /^(?:来源|资料来源|数据边界|事实边界)/.test(sentence) ||
      /^https?:/i.test(sentence)
    ) {
      continue;
    }
    const projected = sentences.join(' ').length + sentence.length;
    if (projected > maxChars && sentences.length > 0) {
      break;
    }
    if (projected > maxChars && sentences.length === 0) {
      const clauses = sentence.split(languageMode === 'en' ? /[,;]/ : /[，；]/);
      let first = '';
      for (const clause of clauses) {
        const candidate = first.length === 0 ?
          clause.trim() : `${first}${languageMode === 'en' ? ', ' : '，'}${clause.trim()}`;
        if (candidate.length > maxChars && first.length > 0) {
          break;
        }
        first = candidate;
      }
      sentences.push(
        ensureSentenceEnd(first.length > 0 ? first : sentence, languageMode)
      );
      break;
    }
    sentences.push(ensureSentenceEnd(sentence, languageMode));
    if (sentences.length >= 2) {
      break;
    }
  }
  if (sentences.length === 0) {
    return '';
  }
  return sentences.join(' ').trim();
}

export function spokenRailSummary(itemName: string): string {
  const match = itemName.match(
    /^([A-Z0-9]+)\s+(\d{2}:\d{2})→(\d{2}:\d{2})\s+(.+?)→([^\s]+)\s+(.+?)\s+¥([\d.]+)\s+(.+)$/
  );
  if (match === null) {
    return compactSpokenReply(itemName, 'zh-CN', 72);
  }
  const remaining = match[8].trim();
  const inventory = /^\d+张$/.test(remaining) ?
    `，还剩${remaining.substring(0, remaining.length - 1)}张` :
    (remaining.length > 0 ? `，${remaining}` : '');
  return `${match[1]}，${clockForSpeech(match[2])}从${match[4]}发，` +
    `${clockForSpeech(match[3])}到${match[5]}，` +
    `${match[6]}${match[7]}元${inventory}。`;
}

export function clockForSpeech(value: string): string {
  const match = value.match(/^(\d{1,2}):(\d{2})$/);
  if (match === null) {
    return value;
  }
  const hour = `${Number(match[1])}`;
  const minute = Number(match[2]);
  return minute === 0 ? `${hour}点` : `${hour}点${minute}分`;
}

function ensureSentenceEnd(value: string, languageMode: string): string {
  const text = value.trim();
  if (languageMode === 'en') {
    return /[.!?]$/.test(text) ? text : `${text}.`;
  }
  return /[。！？!?]$/.test(text) ? text : `${text}。`;
}
