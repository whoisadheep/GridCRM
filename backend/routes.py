import datetime
import os
from functools import wraps
from flask import Blueprint, request, jsonify, g
from werkzeug.security import generate_password_hash, check_password_hash
from utils import extract_call_info, process_command
from firebase_admin import messaging, firestore, auth as fb_auth
import firebase_admin

api_bp = Blueprint('api', __name__)

TRIAL_DAYS = 3
MAX_COMMAND_CHARS = 2000
MAX_EXTRACT_CHARS = 4000


def _token_to_str(token):
    """Safely convert a custom token to a string."""
    return token.decode('utf-8') if isinstance(token, bytes) else str(token)


def _verify_secret(stored_secret, provided_secret, doc_ref=None, field_name=None):
    """Verify hashed secret, with transparent upgrade for legacy plaintext records."""
    if not stored_secret or not provided_secret:
        return False
    if stored_secret.startswith(('scrypt:', 'pbkdf2:')):
        return check_password_hash(stored_secret, provided_secret)
    if stored_secret == provided_secret:
        if doc_ref and field_name:
            try:
                doc_ref.update({field_name: generate_password_hash(provided_secret)})
            except Exception as e:
                print(f"Failed to upgrade {field_name} hash: {e}")
        return True
    return False


def require_auth(f):
    @wraps(f)
    def decorated(*args, **kwargs):
        if not firebase_admin._apps:
            return jsonify({"error": "Firebase not initialized"}), 500
        auth_header = request.headers.get('Authorization', '')
        if not auth_header.startswith('Bearer '):
            return jsonify({"error": "Missing or invalid Authorization header"}), 401
        id_token = auth_header.split('Bearer ', 1)[1].strip()
        if not id_token:
            return jsonify({"error": "Empty auth token"}), 401
        try:
            decoded = fb_auth.verify_id_token(id_token)
        except Exception:
            return jsonify({"error": "Invalid or expired auth token"}), 401

        g.auth_uid = decoded['uid']
        g.role = decoded.get('role', 'admin')
        g.owner_id = decoded.get('ownerId') or decoded['uid']
        return f(*args, **kwargs)

    return decorated


def get_or_create_user_trial(doc_ref, doc_data):
    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()
    updates = {}

    created_at = doc_data.get('created_at')
    if not created_at:
        created_at = now_iso
        updates['created_at'] = now_iso

    if 'is_subscribed' not in doc_data:
        updates['is_subscribed'] = False

    if updates and doc_ref:
        try:
            doc_ref.update(updates)
        except Exception as e:
            print(f"Error updating user trial fields: {e}")

    is_subscribed = bool(doc_data.get('is_subscribed', False))
    return created_at, is_subscribed


def _send_tech_notification(db, owner_id, tech_name, title, body):
    techs = (
        db.collection('technicians')
        .where('ownerId', '==', owner_id)
        .where('name', '==', tech_name)
        .get()
    )
    if not techs:
        return False, "Technician not found", 404

    fcm_token = techs[0].to_dict().get('fcm_token')
    if not fcm_token:
        return False, "Technician does not have push notifications enabled", 400

    try:
        msg = messaging.Message(
            notification=messaging.Notification(title=title, body=body),
            token=fcm_token,
        )
        messaging.send(msg)
        return True, "Notification sent", 200
    except Exception as e:
        print(f"Error sending push notification: {e}")
        return False, str(e), 500


@api_bp.route('/login', methods=['POST'])
def login():
    data = request.get_json()
    if not data or 'role' not in data:
        return jsonify({"error": "Missing credentials"}), 400

    if not firebase_admin._apps:
        return jsonify({"error": "Firebase not initialized"}), 500

    role = data['role']
    db = firestore.client()

    if role == 'admin':
        username = data.get('username', '').strip() if data.get('username') else None
        password = data.get('password')
        if not username or not password:
            return jsonify({"error": "Username and password required"}), 400

        admins = db.collection('admins').where('username', '==', username).get()
        if admins:
            admin_doc = admins[0]
            admin_data = admin_doc.to_dict()
            if _verify_secret(admin_data.get('password'), password, admin_doc.reference, 'password'):
                if 'ownerId' not in admin_data:
                    admin_doc.reference.update({'ownerId': username})
                created_at, is_subscribed = get_or_create_user_trial(admin_doc.reference, admin_data)
                custom_token = fb_auth.create_custom_token(
                    username,
                    {'role': 'admin', 'ownerId': username},
                )
                return jsonify({
                    "success": True,
                    "role": "admin",
                    "username": username,
                    "owner_id": username,
                    "created_at": created_at,
                    "is_subscribed": is_subscribed,
                    "custom_token": _token_to_str(custom_token),
                    "trial_days": TRIAL_DAYS
                }), 200

        return jsonify({"error": "Invalid admin credentials"}), 401

    elif role == 'technician':
        name = data.get('name', '').strip() if data.get('name') else None
        pin = data.get('pin')
        owner_hint = data.get('owner_id', '').strip() if data.get('owner_id') else None

        if not name or not pin:
            return jsonify({"error": "Name and PIN required"}), 400

        query = db.collection('technicians').where('name', '==', name)
        if owner_hint:
            query = query.where('ownerId', '==', owner_hint)
        techs = query.get()

        matched = []
        for doc in techs:
            tdata = doc.to_dict()
            if _verify_secret(tdata.get('pin'), pin, doc.reference, 'pin'):
                matched.append((doc, tdata))

        if len(matched) > 1:
            return jsonify({"error": "Multiple matching accounts found; please provide Admin Username / Workspace ID."}), 409

        if matched:
            tech_doc, tech_data = matched[0]
            owner_id = tech_data.get('ownerId')
            if not owner_id:
                return jsonify({"error": "Technician account is not linked to an organization"}), 400

            created_at, is_subscribed = get_or_create_user_trial(tech_doc.reference, tech_data)
            tech_uid = f"tech_{tech_doc.id}"
            custom_token = fb_auth.create_custom_token(
                tech_uid,
                {'role': 'technician', 'ownerId': owner_id, 'technicianName': name},
            )
            return jsonify({
                "success": True,
                "role": "technician",
                "technician_name": name,
                "owner_id": owner_id,
                "created_at": created_at,
                "is_subscribed": is_subscribed,
                "custom_token": _token_to_str(custom_token),
                "trial_days": TRIAL_DAYS
            }), 200

        return jsonify({"error": "Invalid technician credentials"}), 401

    return jsonify({"error": "Invalid role"}), 400


@api_bp.route('/register', methods=['POST'])
def register():
    data = request.get_json()
    if not data or 'role' not in data:
        return jsonify({"error": "Missing registration details"}), 400

    if not firebase_admin._apps:
        return jsonify({"error": "Firebase not initialized"}), 500

    role = data['role']
    db = firestore.client()
    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()

    if role == 'admin':
        username = data.get('username', '').strip() if data.get('username') else None
        password = data.get('password')
        if not username or not password:
            return jsonify({"error": "Username and password required"}), 400

        existing = db.collection('admins').where('username', '==', username).get()
        if existing:
            return jsonify({"error": "Admin username already exists"}), 409

        db.collection('admins').add({
            'username': username,
            'ownerId': username,
            'password': generate_password_hash(password),
            'created_at': now_iso,
            'is_subscribed': False
        })
        return jsonify({
            "success": True,
            "message": "Admin account created",
            "created_at": now_iso,
            "trial_days": TRIAL_DAYS
        }), 201

    elif role == 'technician':
        name = data.get('name', '').strip() if data.get('name') else None
        pin = data.get('pin')
        owner_id = (data.get('owner_id') or data.get('ownerId') or '').strip()
        if not name or not pin or not owner_id:
            return jsonify({"error": "Name, PIN, and owner_id are required"}), 400

        admin_exists = db.collection('admins').where('username', '==', owner_id).get()
        if not admin_exists:
            return jsonify({"error": "Invalid organization owner_id"}), 404

        existing = (
            db.collection('technicians')
            .where('ownerId', '==', owner_id)
            .where('name', '==', name)
            .get()
        )
        if existing:
            return jsonify({"error": "Technician name already exists"}), 409

        db.collection('technicians').add({
            'ownerId': owner_id,
            'name': name,
            'pin': generate_password_hash(pin),
            'phone': data.get('phone', ''),
            'email': data.get('email', ''),
            'specialty': data.get('specialty', ''),
            'created_at': now_iso,
            'is_subscribed': False
        })
        return jsonify({
            "success": True,
            "message": "Technician account created",
            "created_at": now_iso,
            "trial_days": TRIAL_DAYS
        }), 201

    return jsonify({"error": "Invalid role"}), 400


@api_bp.route('/subscription/status', methods=['GET'])
@require_auth
def subscription_status():
    db = firestore.client()
    owner_id = g.owner_id

    docs = db.collection('admins').where('username', '==', owner_id).get()
    if docs:
        user_doc = docs[0]
        d = user_doc.to_dict()
        created_at_str, is_sub = get_or_create_user_trial(user_doc.reference, d)
        return jsonify({
            "trial_days": TRIAL_DAYS,
            "created_at": created_at_str,
            "is_subscribed": is_sub
        }), 200

    return jsonify({"trial_days": TRIAL_DAYS, "is_subscribed": False}), 200


@api_bp.route('/subscription/upgrade', methods=['POST'])
def subscription_upgrade():
    webhook_secret = os.environ.get('PAYMENT_WEBHOOK_SECRET')
    provided_secret = request.headers.get('X-Webhook-Secret')
    if not webhook_secret or provided_secret != webhook_secret:
        return jsonify({"error": "Unauthorized"}), 403

    data = request.get_json() or {}
    username = data.get('username')
    role = data.get('role', 'admin')

    if not firebase_admin._apps:
        return jsonify({"error": "Firebase not initialized"}), 500

    db = firestore.client()
    collection = 'admins' if role == 'admin' else 'technicians'
    field = 'username' if role == 'admin' else 'name'

    if username:
        docs = db.collection(collection).where(field, '==', username).get()
        if docs:
            docs[0].reference.update({'is_subscribed': True})

    return jsonify({"success": True, "message": "Successfully upgraded to Pro subscription!", "is_subscribed": True}), 200


@api_bp.route('/calls/extract', methods=['POST'])
@require_auth
def extract_call():
    data = request.get_json()
    if not data or 'raw_text' not in data:
        return jsonify({"error": "Missing raw_text in request body"}), 400

    raw_text = str(data['raw_text'])
    if len(raw_text) > MAX_EXTRACT_CHARS:
        return jsonify({"error": f"raw_text exceeds {MAX_EXTRACT_CHARS} characters"}), 400

    extracted = extract_call_info(raw_text)
    return jsonify(extracted), 200


@api_bp.route('/notify', methods=['POST'])
@require_auth
def notify_technician():
    data = request.get_json()
    if not data:
        return jsonify({"error": "Missing request body"}), 400

    tech_name = data.get("technician_assigned", "").strip() if data.get("technician_assigned") else None
    title = data.get("title", "New Call Assigned")
    body = data.get("body", "You have a new high priority call.")

    if not tech_name:
        return jsonify({"error": "technician_assigned is required"}), 400

    db = firestore.client()
    ok, message, status_code = _send_tech_notification(db, g.owner_id, tech_name, title, body)
    if ok:
        return jsonify({"success": True, "message": message}), status_code
    return jsonify({"error": message}), status_code


@api_bp.route('/assistant', methods=['POST'])
@require_auth
def assistant_command():
    data = request.get_json()
    if not data or 'command' not in data:
        return jsonify({"error": "Missing 'command' in request body"}), 400

    command_text = str(data['command'])
    if len(command_text) > MAX_COMMAND_CHARS:
        return jsonify({"error": f"command exceeds {MAX_COMMAND_CHARS} characters"}), 400

    uid = g.owner_id
    intent = process_command(command_text)

    if not intent:
        return jsonify({"error": "Could not understand command."}), 400

    action = intent.get("action")
    target_name = intent.get("target_name", "").strip() if intent.get("target_name") else None
    customer_name = intent.get("customer_name", "").strip() if intent.get("customer_name") else None
    params = intent.get("parameters", {})

    if action == "unknown":
        reply = intent.get("reply", "I can only help manage service calls and technicians.")
        return jsonify({"message": reply}), 200

    admin_only_actions = {"add_technician", "delete_technician", "update_technician", "delete_call"}
    if action in admin_only_actions and g.role != 'admin':
        return jsonify({"error": "Only admins can perform this action."}), 403

    db = firestore.client()

    if action == "get_technicians":
        techs = db.collection('technicians').where('ownerId', '==', uid).get()
        names = [t.to_dict().get('name') for t in techs]
        if names:
            return jsonify({"message": f"The current technicians are: {', '.join(names)}."}), 200
        return jsonify({"message": "There are no technicians currently registered."}), 200

    elif action == "add_technician":
        tech_name_raw = target_name or customer_name or params.get("technician_assigned")
        tech_name = tech_name_raw.strip() if tech_name_raw else None
        if not tech_name:
            return jsonify({"error": "I need a name to add a technician."}), 400

        pin = str(params.get("technician_pin", "0000"))
        spec = params.get("technician_specialty", "")
        phone = params.get("phone", "")

        db.collection('technicians').add({
            'ownerId': uid,
            'name': tech_name,
            'pin': generate_password_hash(pin),
            'specialty': spec,
            'phone': phone,
            'email': '',
            'created_at': datetime.datetime.now(datetime.timezone.utc).isoformat()
        })
        return jsonify({"message": f"Successfully added {tech_name} as a technician."}), 200

    elif action == "delete_technician":
        if not target_name:
            return jsonify({"error": "I need to know who to delete."}), 400
        techs = db.collection('technicians').where('ownerId', '==', uid).where('name', '==', target_name).get()
        if not techs:
            return jsonify({"error": f"Technician {target_name} not found."}), 404
        for t in techs:
            t.reference.delete()
        return jsonify({"message": f"Successfully removed technician {target_name}."}), 200

    elif action == "update_technician":
        if not target_name:
            return jsonify({"error": "I need to know who to update."}), 400
        techs = db.collection('technicians').where('ownerId', '==', uid).where('name', '==', target_name).get()
        if not techs:
            return jsonify({"error": f"Technician {target_name} not found."}), 404
        updates = {}
        if params.get("technician_specialty"):
            updates["specialty"] = params.get("technician_specialty")
        if params.get("phone"):
            updates["phone"] = params.get("phone")
        if updates:
            techs[0].reference.update(updates)
            return jsonify({"message": f"Successfully updated technician {target_name}."}), 200
        return jsonify({"message": "No updates were specified."}), 200

    elif action == "delete_call":
        if not target_name:
            return jsonify({"error": "I need the customer name to delete their call."}), 400
        all_calls = db.collection('calls').where('ownerId', '==', uid).limit(200).get()
        call_doc = next(
            (c for c in all_calls if c.to_dict().get('customer', {}).get('name') and target_name.lower() in c.to_dict().get('customer', {}).get('name', '').lower()),
            None
        )
        if not call_doc:
            return jsonify({"error": f"No calls found for {target_name}."}), 404
        for sub in ('images', 'taken_items'):
            for sub_doc in call_doc.reference.collection(sub).get():
                sub_doc.reference.delete()
        call_doc.reference.delete()
        return jsonify({"message": f"Successfully deleted the call for {target_name}."}), 200

    elif action == "get_calls":
        calls = db.collection('calls').where('ownerId', '==', uid).where('status', '==', 'Pending').get()
        if not calls:
            return jsonify({"message": "There are currently no pending calls."}), 200
        return jsonify({"message": f"There are {len(calls)} pending calls currently in the system."}), 200

    elif action == "create_call":
        c_name_raw = customer_name or target_name or "Unknown Customer"
        c_name = c_name_raw.strip() if c_name_raw else "Unknown Customer"
        phone = params.get("phone") or ''

        new_call_ref = db.collection('calls').document()
        status = params.get("status", "Pending")
        now_dt = datetime.datetime.now(datetime.timezone.utc)
        call_data = {
            'ownerId': uid,
            'customer': {
                'name': c_name,
                'phone': phone
            },
            'call_type': "Service",
            'problem_description': params.get("problem_description", "No description provided"),
            'priority': params.get("priority", "Medium"),
            'status': status,
            'technician_assigned': params.get("technician_assigned", "").strip() if params.get("technician_assigned") else None,
            'raw_input': command_text,
            'created_at': firestore.SERVER_TIMESTAMP,
            'updated_at': firestore.SERVER_TIMESTAMP,
            'updates': [
                {
                    'note': "AI Assistant: Call created.",
                    'status_change': status,
                    'timestamp': now_dt,
                }
            ]
        }
        new_call_ref.set(call_data)

        return jsonify({
            "message": f"Successfully created a new call for {c_name}."
        }), 200

    elif action == "update_call":
        if not target_name:
            return jsonify({"error": "Could not identify which customer to update."}), 400

        all_calls = (
            db.collection('calls')
            .where('ownerId', '==', uid)
            .order_by('created_at', direction=firestore.Query.DESCENDING)
            .limit(200)
            .get()
        )
        call_doc = None
        matched_customer_name = None

        for c in all_calls:
            c_data = c.to_dict()
            cust = c_data.get('customer', {})
            cust_name = cust.get('name', '')
            if cust_name and target_name.lower() in cust_name.lower():
                call_doc = c
                matched_customer_name = cust_name
                break

        if not call_doc:
            return jsonify({"error": f"No active calls found for customer '{target_name}'."}), 404

        call_data = call_doc.to_dict()
        new_status = params.get("status")
        new_priority = params.get("priority")
        new_tech = params.get("technician_assigned", "").strip() if params.get("technician_assigned") else None

        note_parts = []
        update_payload = {'updated_at': firestore.SERVER_TIMESTAMP}

        if new_status and new_status != call_data.get('status'):
            note_parts.append(f"Status changed to {new_status}")
            update_payload['status'] = new_status
        if new_priority and new_priority != call_data.get('priority'):
            note_parts.append(f"Priority changed to {new_priority}")
            update_payload['priority'] = new_priority
        if new_tech and new_tech != call_data.get('technician_assigned'):
            note_parts.append(f"Assigned to {new_tech}")
            update_payload['technician_assigned'] = new_tech

        if not note_parts:
            return jsonify({"message": "No changes needed."}), 200

        update_note = "AI Assistant: " + ", ".join(note_parts)
        update_payload['updates'] = firestore.ArrayUnion([
            {
                'note': update_note,
                'status_change': new_status if new_status else None,
                'timestamp': datetime.datetime.now(datetime.timezone.utc),
            }
        ])
        call_doc.reference.update(update_payload)

        if new_tech and (call_data.get('priority') == 'High' or new_priority == 'High'):
            prefix = "Call Upgraded to High Priority" if new_priority == 'High' else "New High Priority Call"
            _send_tech_notification(
                db,
                uid,
                new_tech,
                f"{prefix}: {matched_customer_name}",
                params.get("problem_description", "Urgent")
            )

        return jsonify({"message": f"Successfully updated call for {matched_customer_name}."}), 200

    return jsonify({"error": "Action not supported."}), 400
