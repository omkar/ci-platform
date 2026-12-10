// Prints what this controller is made of, one fact per line and in a
// fixed order: version, executors, agents, jobs, users, roles, plugins.
// scripts/check.sh runs it on the controller and reads the lines. Two
// controllers that print the same thing are set up the same.
import com.synopsys.arc.jenkins.plugins.rolestrategy.RoleType
import hudson.model.User
import hudson.security.HudsonPrivateSecurityRealm
import jenkins.model.Jenkins

def jenkins = Jenkins.get()

println "jenkins ${Jenkins.VERSION}"
println "controller executors ${jenkins.numExecutors}"

jenkins.nodes.sort { it.nodeName }.each { node ->
    def state = node.toComputer()?.online ? 'online' : 'offline'
    println "agent ${node.nodeName} executors ${node.numExecutors} labels [${node.labelString}] ${state}"
}

jenkins.items.sort { it.name }.each { job ->
    def digest = hudson.Util.getDigestOf(job.configFile.asString()).take(12)
    println "job ${job.name} ${job.class.simpleName} config ${digest}"
}

// Only accounts that can sign in. Jenkins also keeps a record for each
// person whose commits it has built, and those are not accounts.
User.getAll().findAll { it.getProperty(HudsonPrivateSecurityRealm.Details) != null }
    .collect { it.id }.sort().each { println "user ${it}" }

def roles = jenkins.authorizationStrategy.getGrantedRolesEntries(RoleType.Global)
roles.sort { it.key.name }.each { role, members ->
    def who = members.collect { "${it.type.toString().toLowerCase()} ${it.sid}" }.sort().join(', ')
    def can = role.permissions.collect { "${it.group.title}/${it.name}" }.sort().join(', ')
    println "role ${role.name} [${who}] can ${can}"
}

jenkins.pluginManager.plugins.collect { "${it.shortName}:${it.version}" }.sort().each {
    println "plugin ${it}"
}

// Nothing to return: the lines above are the answer.
null
