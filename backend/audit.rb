# frozen_string_literal: true
require 'json'

module Audit
  def self.log(db, actor:, action:, entity_type:, entity_id: nil, summary: nil, before: nil, after: nil)
    actor_id = actor.is_a?(Hash) ? actor['id'] : nil
    actor_name = actor.is_a?(Hash) ? (actor['username'] || 'system') : (actor || 'system').to_s
    db.insert('audit_logs', {
      actor_user_id: actor_id,
      actor_username: actor_name,
      action: action.to_s.upcase,
      entity_type: entity_type.to_s,
      entity_id: entity_id&.to_s,
      summary: summary,
      before_json: before ? JSON.generate(before) : nil,
      after_json: after ? JSON.generate(after) : nil
    })
  rescue => e
    warn "[Audit] Failed to log: #{e.message}"
  end

  def self.list(db, entity_type: nil, action: nil, q: nil, limit: 100)
    where = []
    params = []
    if entity_type && !entity_type.empty?
      where << 'entity_type = ?'
      params << entity_type
    end
    if action && !action.empty?
      where << 'action = ?'
      params << action.upcase
    end
    if q && !q.empty?
      where << '(lower(summary) LIKE ? OR lower(actor_username) LIKE ? OR lower(entity_id) LIKE ?)'
      like = "%#{q.downcase}%"
      params.push(like, like, like)
    end
    sql = 'SELECT * FROM audit_logs'
    sql += " WHERE #{where.join(' AND ')}" unless where.empty?
    sql += " ORDER BY id DESC LIMIT #{[limit.to_i, 500].min.clamp(1, 500)}"
    db.query(sql, params)
  end
end
