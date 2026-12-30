{
  "workflow": 2,
  "$schema": "adflow-change-card-v1",
  "id": "C[001~999]",
  "title": "简述变更核心要义",
  "version": "",
  "created": "",
  "type": "BugFix",
  "status": "draft",
  "branch": "fix/C[001~999]-[short-desc]",
  "is_hotfix": false,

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
    "涉及的设计规则编号，如 R1.1；设计没有编号时删去本字段"
  ],
  "related": [
    {
      "id": "相关卡号；没有时删去本字段",
      "reason": "与本卡的关系，如首次引入该问题"
    }
  ],

  "why": "一两句话说明为什么要改。",
  "not_doing": [
    "容易误做但不属于本卡的内容，以及它归哪张卡"
  ],

  "symptom": {
    "description": "看到了什么。缺陷必填；其他类型删去 symptom、reproduce、root_cause 与 regression_test",
    "source": "来自谁、何时，或哪份日志；关键内容直接写在这里"
  },
  "reproduce": {
    "steps": [
      "能重现问题的操作或命令"
    ],
    "actual": "实际结果，写出具体数值",
    "expected": "期望结果"
  },
  "root_cause": {
    "cause": "问题的根本原因",
    "confirmed_by": "怎样确认的，如对照实验或日志中的关键数字"
  },

  "changes": [
    {
      "scope": "接口契约 / 业务规则 / 异常流",
      "before": "改动前的旧逻辑",
      "after": "改动后的新逻辑",
      "impact": "受影响的业务或调用方"
    }
  ],

  "design": {
    "modified": true,
    "rule_diff": {
      "before": "设计方案中的旧规则描述，注明规则编号；不改设计时 modified 填 false 并删去 rule_diff",
      "after": "设计方案中的新规则描述"
    }
  },

  "regression_test": "防止问题再次出现的测试名称，以及它检查什么",

  "verification": {
    "result": null,
    "run_id": "",
    "user_quote": "",
    "signoff": "",
    "signoff_run_id": "",
    "checks": [
      {
        "item": "全量测试",
        "true_if": "全部通过，退出码为 0，含本卡的回归测试",
        "false_if": "存在任何测试失败、报错或缺少本卡的回归测试",
        "evidence": "",
        "result": null
      },
      {
        "rule": "对应的规则编号；没有时删去本字段",
        "item": "具体情形，如筛选出 12 条后导出",
        "true_if": "期望结果，如文件中有 12 行",
        "false_if": "可选，怎样算失败，如行数与筛选结果不同",
        "evidence": "",
        "result": null
      },
      {
        "item": "相邻功能，写明具体是哪一项",
        "true_if": "行为与改动前一致",
        "false_if": "出现改动前没有的变化",
        "evidence": "",
        "result": null
      }
    ]
  },

  "sync": {
    "design_pinned": false,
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
