{
  "workflow": 2,
  "$schema": "adflow-task-card-v1",
  "id": "T[01~99]",
  "title": "简述任务目标",
  "version": "",
  "created": "",
  "milestone": "M[1~99]-里程碑名",
  "status": "pending",
  "branch": "feat/T[01~99]-[short-desc]",
  "depends_on": [],

  "handoff": {},
  "target": {
    "module": "模块名",
    "design_doc": "docs/devel/design/01-系统核心设计方案.md",
    "design_topic": "CoreService",
    "design_version": {
      "commit": "由建卡命令填写；为空时先提交设计文档，再填它最近一次提交的提交号",
      "date": "由建卡命令填写；该次提交的日期"
    }
  },
  "implements": [
    "本任务实现的设计规则编号，如 R1.1；不抄规则正文，设计没有编号时写小节标题"
  ],
  "related": [
    {
      "id": "相关卡号；没有时删去本字段，必须等待的任务写入 depends_on",
      "reason": "与本卡的关系，如另一平台的同一功能"
    }
  ],

  "goal": "一两句话说明本任务交付什么能力。",
  "not_doing": [
    "容易误做但不属于本任务的内容，以及它归哪张卡"
  ],
  "shared": {
    "uses": [
      {
        "interface": "使用的接口或数据格式；没有共用接口时删去 shared",
        "from": "由哪张卡提供"
      }
    ],
    "provides": [
      {
        "interface": "提供的接口或数据格式，写明输入与输出",
        "to": "供哪张卡使用"
      }
    ]
  },
  "prototype": "讨论定稿的原型文件路径，如 docs/assets/ui-export.png；没有界面时删去本字段",
  "decisions": [
    {
      "decision": "影响实现的用户决定；没有时删去本字段",
      "date": "决定日期"
    }
  ],

  "tasks": [
    {
      "id": "T01-1",
      "title": "子任务标题",
      "capability": "说明交付的具体能力、数据结构或接口签名",
      "rules": [
        "本步对应的规则编号"
      ],
      "done": false
    }
  ],

  "acceptance": {
    "result": null,
    "run_id": "",
    "user_quote": "",
    "signoff": "",
    "signoff_run_id": "",
    "checks": [
      {
        "rule": "对应的规则编号，implements 中每个编号至少一项",
        "item": "具体情形，如筛选出 0 条",
        "true_if": "期望结果，如导出按钮置灰",
        "false_if": "可选，怎样算失败，如按钮仍可点击",
        "evidence": "",
        "result": null
      },
      {
        "item": "全量测试",
        "true_if": "全部通过，退出码为 0",
        "false_if": "存在任何测试失败或报错",
        "evidence": "",
        "result": null
      }
    ]
  },
  "sync": {
    "commit": "",
    "tag": ""
  },
  "seal": {
    "contract": 1
  },
  "gate": {
    "tool": "adflow-verify",
    "version": "1.12.0",
    "ran_at": "",
    "exit_code": null
  }
}
