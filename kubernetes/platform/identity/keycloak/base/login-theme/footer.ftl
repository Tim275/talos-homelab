<#macro content>
  <#-- client name is "<service> <company>" -->
  <#assign company = ((client.name)!"")?keep_after(" ")>
  <p id="company"><#if company?has_content>${company}<#else>${(realm.displayName)!""}</#if></p>
</#macro>
